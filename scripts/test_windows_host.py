"""Offline tests. Never use a desktop account, Windows tasks or a live project."""
import io
import subprocess
import sys
import plistlib
import hashlib
import zipfile
import host_ipa as ipa
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch, Mock
from xml.etree import ElementTree

import windows_host as host


class WindowsTests(unittest.TestCase):
    def test_retired_entry_points(self):
        for action in ("worker", "menu", "setup", "start", "deploy", "owner"):
            run = subprocess.run([sys.executable, "-I", str(Path(host.__file__)), action],
                                 stdin=subprocess.DEVNULL, capture_output=True, timeout=10)
            self.assertEqual(run.returncode, 2)
            self.assertIn(b"dismesso", run.stdout)

    def test_legacy_task_xml(self):
        path = Path("FRB & test/scripts/windows_host.py")
        root = ElementTree.fromstring(host.task_xml("PC\\Test", "pythonw.exe", path))
        fields = {e.tag.split("}")[-1]: e.text for e in root.iter()}
        self.assertIn("LogonTrigger", fields)
        self.assertEqual(fields["UserId"], "PC\\Test")
        self.assertEqual(fields["LogonType"], "InteractiveToken")
        self.assertEqual(fields["RunLevel"], "LeastPrivilege")
        self.assertEqual(fields["MultipleInstancesPolicy"], "IgnoreNew")
        self.assertEqual(fields["Arguments"], f'-I -X utf8 "{path}" worker')
        self.assertNotIn("Password", fields)

    def test_personal_and_wrong_project_credentials_are_rejected(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp, "adc.json")
            with self.assertRaises(host.Problem):
                host.validate_adc(path)
            url = "https://iamcredentials.googleapis.com/v1/projects/-/serviceAccounts/" + host.SA
            info = {"type":"impersonated_service_account", "source_credentials":{"type":"authorized_user"},
                    "service_account_impersonation_url":url + ":generateAccessToken"}
            path.write_text(json.dumps(info))
            host.validate_adc(path)
            for change in ({"type":"service_account"}, {"type":"authorized_user"},
                           {"service_account_impersonation_url":url.replace(host.PROJECT, "demo-frb")},
                           {"source_credentials":{"type":"service_account"}}):
                path.write_text(json.dumps({**info, **change}))
                with self.assertRaises(host.Problem):
                    host.validate_adc(path)

    def test_runtime_clears_foreign_configuration(self):
        with patch.dict(host.os.environ, {"GOOGLE_APPLICATION_CREDENTIALS":"other", "GCLOUD_PROJECT":"other",
                         "FIRESTORE_EMULATOR_HOST":"local", "FRB_OWNER_EMAIL":"owner", "NODE_OPTIONS":"other",
                         "FIREBASE_AUTH_EMULATOR_HOST":"local", "HOME":"test"}, clear=True):
            with patch.object(host,"validate_adc"):
                self.assertEqual(host.runtime_env(), {"GOOGLE_APPLICATION_CREDENTIALS":str(host.ADC),
                    "GCLOUD_PROJECT":host.PROJECT, "HOME":"test"})

    def test_worker_stops_and_records_no_private_log(self):
        with tempfile.TemporaryDirectory() as temp:
            pause = Path(temp, "stop")
            child = Mock()
            child.stdout = io.BytesIO(b"FRB worker started\nprivate log\nFRB worker online\n")
            child.poll.side_effect = [None, None, None, 0]
            with (patch.object(host, "PAUSE", pause), patch.object(host, "record") as record,
                  patch.object(host, "executable", return_value="node.exe"), patch.object(host, "runtime_env", return_value={}),
                  patch.object(host.subprocess, "CREATE_NO_WINDOW", 0, create=True),
                  patch.object(host.subprocess, "Popen", return_value=child) as started,
                  patch.object(host.time, "sleep", side_effect=lambda _:pause.touch())):
                host.worker()
                self.assertEqual(started.call_args.args[0],["node.exe","server.js","worker"])
                child.terminate.assert_called_once()
                self.assertNotIn("private log", str(record.call_args_list))
                record.assert_any_call("Gestore collegato a Firestore.")
                record.assert_called_with("Gestore fermato")
                host.worker()
                started.assert_called_once()

    def test_impersonation_without_positional_account(self):
        with patch.object(host,"google") as google, patch.object(host,"validate_adc") as validate:
            host.authorize_worker()
            google.assert_called_once_with("auth","application-default","login","--disable-quota-project",
                    "--impersonate-service-account="+host.SA,capture=False)
            validate.assert_called_once()

    def test_resume_only_configured_identity_and_check_before_deploy(self):
        with tempfile.TemporaryDirectory() as temp:
            path=Path(temp)
            installed=path/"node_modules"/"firebase-admin"/"package.json"
            installed.parent.mkdir(parents=True)
            installed.touch()
            calls=[]
            with (patch.object(host,"GC",path),patch.object(host,"APP",path),patch.object(host,"ADC",path/"missing"),
                  patch.object(host,"google",side_effect=["wrong",host.SA]),
                  patch.object(host,"authorize_worker",side_effect=lambda:calls.append("auth")),
                  patch.object(host,"verify_worker",side_effect=lambda:calls.append("verified")),
                  patch.object(host,"deploy",side_effect=lambda:calls.append("deploy")),
                  patch.object(host,"schedule",side_effect=lambda:calls.append("start"))):
                with self.assertRaises(host.Problem):
                    host.resume()
                self.assertEqual(calls,[])
                host.resume()
                self.assertEqual(calls,["auth","verified","deploy","start"])

    def test_deploy_uses_private_cli_and_repairs_missing_rc(self):
        with tempfile.TemporaryDirectory() as temp:
            path=Path(temp)
            modules=path/"node_modules"
            cli=modules/"firebase-tools"/"lib"/"bin"/"firebase.js"
            cli.parent.mkdir(parents=True)
            cli.touch()
            (modules/"firebase-tools"/"package.json").write_text(json.dumps({"version":host.CLI_VERSION}))
            calls=[]
            def run(args,**kwargs):
                calls.append(args)
                if args[0]=="npm.cmd":
                    self.assertIn("firebase-tools@"+host.CLI_VERSION,args)
                    self.assertIn("rc@1.2.8",args)
                    self.assertIn(str(path/"cache"),args)
                    (modules/"rc").mkdir()
                    (modules/"rc"/"package.json").write_text("{}")
                return ""
            with (patch.object(host,"CLI_HOME",path),patch.object(host,"executable",side_effect=lambda name:name),
                  patch.object(host,"run",side_effect=run),patch.object(host,"record")):
                host.deploy()
                self.assertEqual(calls[-1],["node.exe",str(cli),"deploy","--project",host.PROJECT,
                                             "--only","firestore:rules,firestore:indexes"])
                self.assertEqual(host.firebase_command(),["node.exe",str(cli)])
                self.assertEqual(sum(cmd[0]=="npm.cmd" for cmd in calls),1)

    def test_manual_launch_without_task_or_auth_bypass(self):
        with tempfile.TemporaryDirectory() as temp:
            pause=Path(temp,"stop")
            pause.touch()
            with (patch.object(host,"PAUSE",pause),patch.object(host,"node") as node,
                  patch.object(host,"validate_adc",side_effect=[host.Problem("No login"),None])):
                with self.assertRaises(host.Problem):
                    host.manual()
                self.assertTrue(pause.exists())
                node.assert_not_called()
                host.manual()
                node.assert_called_once_with("worker",seconds=None)
                self.assertFalse(pause.exists())

    def test_only_confirmed_unique_owner_restarts(self):
        with tempfile.TemporaryDirectory() as temp:
            profile={"email":"owner@example.invalid","uid":"test-owner123"}
            with (patch.object(host,"DATA",Path(temp)),patch.object(host,"restart_worker") as restart,
                  patch.object(host,"node",side_effect=[json.dumps(profile),"Owner verified"]) as node,
                  patch("builtins.input",return_value="er123")):
                host.pending_owner()
                restart.assert_called_once()
                self.assertEqual(node.call_args.args,("owner-pending",{
                    "FRB_OWNER_EMAIL":profile["email"],"FRB_OWNER_UID":profile["uid"]}))
                status=Path(temp,"prima-attivazione.txt").read_text(encoding="utf-8")
                self.assertNotIn(profile["email"],status)
                self.assertNotIn(profile["uid"],status)

    def test_cancel_wrong_ambiguous_or_changed_request(self):
        profile=json.dumps({"email":"owner@example.invalid","uid":"test-owner123"})
        for suffix, results in [("",[profile]),("other",[profile]),("er123",[None]),("er123",[profile,None])]:
            with (patch.object(host,"restart_worker") as restart,patch.object(host,"node",side_effect=results) as node,
                  patch("builtins.input",return_value=suffix)):
                with self.assertRaises(host.Problem):
                    host.pending_owner()
                restart.assert_not_called()
                self.assertEqual(node.call_count,len(results))

    def test_restart_after_stop(self):
        with tempfile.TemporaryDirectory() as temp:
            status=Path(temp,"stato.txt")
            status.write_text("Gestore collegato a Firestore.")
            with (patch.object(host,"validate_adc"),patch.object(host,"PAUSE",Path(temp,"fermo")),
                  patch.object(host,"STATUS",status),patch.object(host,"schedule") as start,
                  patch.object(host.time,"sleep",side_effect=lambda _:status.write_text("Gestore fermato"))):
                host.restart_worker()
                self.assertTrue(host.PAUSE.exists())
                start.assert_called_once()

    def test_wait_for_identity_propagation(self):
        with patch.object(host,"google",side_effect=[None,host.SA]), patch.object(host.time,"sleep") as pause:
            host.wait_for_identity()
            pause.assert_called_once_with(3)
        with patch.object(host,"google",return_value="other"), patch.object(host.time,"sleep"):
            with self.assertRaises(host.Problem):
                host.wait_for_identity()

    def test_setup_stops_before_deployment_on_failed_identity(self):
        with tempfile.TemporaryDirectory() as temp:
            with (patch.object(host, "DATA", Path(temp)), patch.object(host,"dependencies"),
                  patch.object(host,"provision",side_effect=host.Problem("not authorized")),
                  patch.object(host,"deploy") as deploy, patch.object(host,"schedule") as schedule):
                with self.assertRaises(host.Problem):
                    host.setup()
                deploy.assert_not_called()
                schedule.assert_not_called()


class IPATests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        base = Path(temp.name)
        self.archive = base/"build.zip"
        self.config = base/"client.plist"
        self.out = base/"copy.ipa"
        self.config.write_bytes(plistlib.dumps({"BUNDLE_ID":ipa.BUNDLE, "PROJECT_ID":"frb-francesco-redi",
                "GOOGLE_APP_ID":"1:123:ios:abcd", "API_KEY":"A"+"0"*38, "GCM_SENDER_ID":"123", "unrelated":"excluded"}))
        binary = io.BytesIO()
        with zipfile.ZipFile(binary,"w") as bundle:
            for prefix, suffix, exe in [(ipa.APP,"","FRB"),(ipa.WIDGET,".widget","FRBWidget")]:
                bundle.writestr(prefix+"Info.plist",plistlib.dumps({"CFBundleIdentifier":ipa.BUNDLE+suffix,"CFBundleVersion":ipa.BUILD,
                    "FRBAppGroup":"group."+ipa.BUNDLE,"MinimumOSVersion":"17.0"}))
                file = zipfile.ZipInfo(prefix+exe)
                file.external_attr = 0o100755 << 16
                bundle.writestr(file,b"app")
        with zipfile.ZipFile(self.archive,"w") as outer:
            outer.writestr("FRB-da-firmare.ipa",binary.getvalue())
        self.digest = hashlib.sha256(self.archive.read_bytes()).hexdigest()

    def test_build_matches_app_and_widget(self):
        for folder in ("FRB", "Widget"):
            info = plistlib.loads((ipa.ROOT / folder / "Info.plist").read_bytes())
            self.assertEqual(info["CFBundleVersion"], ipa.BUILD)

    def test_only_client_configuration_changes(self):
        ipa.make(self.archive,self.config,self.out,self.digest)
        self.assertEqual(self.digest,hashlib.sha256(self.archive.read_bytes()).hexdigest())
        with zipfile.ZipFile(self.out) as output:
            self.assertEqual(output.getinfo(ipa.APP+"FRB").external_attr >> 16,0o100755)
            app = plistlib.loads(output.read(ipa.APP+"Info.plist"))
            self.assertNotIn("FRBAccountURL",app)
            self.assertEqual(app["FRBFirebaseKey"],"A"+"0"*38)
            self.assertEqual(plistlib.loads(output.read(ipa.BACKUP)),
                             dict(appID=app["FRBFirebaseAppID"],sender=app["FRBFirebaseSender"],key=app["FRBFirebaseKey"]))
            self.assertNotIn(ipa.WIDGET+"FRBClient.plist",output.namelist())
            self.assertEqual(app["FRBMessaging"],"NO")
            self.assertNotIn("unrelated",app)
            self.assertNotIn("FRBFirebaseKey",plistlib.loads(output.read(ipa.WIDGET+"Info.plist")))
        with self.assertRaises(ValueError):
            ipa.make(self.archive,self.config,self.out,self.digest)

    def test_invalid_firebase_fields(self):
        config = plistlib.loads(self.config.read_bytes())
        for field, value in (("API_KEY","short"),("GCM_SENDER_ID","456"),("GOOGLE_APP_ID","1:123:ios:")):
            with self.subTest(field=field):
                self.config.write_bytes(plistlib.dumps({**config,field:value}))
                with self.assertRaises(ValueError):
                    ipa.make(self.archive,self.config,self.out,self.digest)
                self.assertFalse(self.out.exists())

    def test_wrong_archive_or_project(self):
        with self.assertRaises(ValueError):
            ipa.make(self.archive,self.config,self.out,"0"*64)
        self.config.write_bytes(plistlib.dumps({"PROJECT_ID":"other"}))
        with self.assertRaises(ValueError):
            ipa.make(self.archive,self.config,self.out,self.digest)
        self.assertFalse(self.out.exists())
