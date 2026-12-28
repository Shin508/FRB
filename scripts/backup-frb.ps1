# PowerShell 7.5+. Only reads the dedicated FRB project.
$ErrorActionPreference = 'Stop'
$project = 'frb-francesco-redi'
$folder = Join-Path $env:LOCALAPPDATA 'FRBHost'
$env:CLOUDSDK_CONFIG = Join-Path $folder 'gcloud'
$token = gcloud.cmd auth print-access-token --project=$project
if (!$token) { throw 'Accesso Google mancante' }
$headers = @{ Authorization="Bearer $token"; 'x-goog-user-project'=$project }
$root = "https://firestore.googleapis.com/v1/projects/$project/databases/(default)"
$rules = 'https://firebaserules.googleapis.com/v1'
function Read-FrbPage([string]$Url) {
    Write-Verbose ($Url.Split('?')[0].Split('/')[-1] -replace '^[a-zA-Z0-9_-]{20,}$','document')
    (Invoke-WebRequest -UseBasicParsing -Uri $Url -Headers $headers).Content | ConvertFrom-Json -DateKind String
}
function Read-FrbPages([string]$Url, [string]$Key) {
    $next = ''
    do {
        $page = Read-FrbPage "$Url&pageToken=$next"
        $page.$Key
        $next = [uri]::EscapeDataString([string]$page.nextPageToken)
    } while ($next)
}
$documents = [System.Collections.Generic.List[object]]::new()
function Read-FrbTree([string]$Parent) {
    $next = ''
    do {
        $body = @{pageSize=100;pageToken=$next} | ConvertTo-Json
        $page = Invoke-RestMethod -Uri "${Parent}:listCollectionIds" -Method Post -ContentType 'application/json' -Headers $headers -Body $body
        foreach ($id in $page.collectionIds) {
            $url = "$Parent/$([uri]::EscapeDataString($id))"
            foreach ($doc in (Read-FrbPages "${url}?showMissing=true&pageSize=300" 'documents')) {
                if (!$doc.name) { continue }
                if ($doc.createTime) { $documents.Add($doc) }
                Read-FrbTree "$url/$([uri]::EscapeDataString($doc.name.Split('/')[-1]))"
            }
        }
        $next = $page.nextPageToken
    } while ($next)
}
Read-FrbTree "$root/documents"
$release = Read-FrbPage "$rules/projects/$project/releases/cloud.firestore"
$source = Read-FrbPage "$rules/$($release.rulesetName)"
$accounts = @(Read-FrbPages "https://identitytoolkit.googleapis.com/v1/projects/$project/accounts:batchGet?maxResults=1000" 'users')
$owner = @($documents | Where-Object name -Like '*/appConfig/owner')
$uid = $owner[0].fields.uid.stringValue
$profile = @($documents | Where-Object name -EQ "projects/$project/databases/(default)/documents/users/$uid")
$identity = @($accounts | Where-Object localId -CEQ $uid)
if (!$uid -or $owner.Count -ne 1 -or $identity.Count -ne 1 -or $profile.Count -ne 1 -or
    $profile[0].fields.role.stringValue -ne 'admin' -or $profile[0].fields.state.stringValue -ne 'active' -or
    !$identity[0].emailVerified -or $identity[0].disabled -or $identity[0].email -cne $profile[0].fields.email.stringValue) {
    throw 'Verifica proprietario fallita'
}
$snapshot = @{
    project=$project; captured=[datetime]::UtcNow.ToString('o'); documents=$documents; users=$accounts
    release=$release; source=$source
    indexes=@(Read-FrbPages "$root/collectionGroups/-/indexes?pageSize=0" 'indexes')
    overrides=@(Read-FrbPages "$root/collectionGroups/-/fields?pageSize=0&filter=indexConfig.usesAncestorConfig%3Dfalse" 'fields')
    auth=Read-FrbPage "https://identitytoolkit.googleapis.com/admin/v2/projects/$project/config"
}
Add-Type -AssemblyName System.Security
$bytes = [Text.Encoding]::UTF8.GetBytes(($snapshot | ConvertTo-Json -Compress -Depth 100))
$sealed = [Security.Cryptography.ProtectedData]::Protect($bytes,$null,'CurrentUser')
$dest = Join-Path $folder ('backup-' + [datetime]::UtcNow.ToString('yyyyMMdd-HHmmss-fff') + '.dpapi')
$file = [IO.File]::Open($dest,'CreateNew','Write','None')
try { $file.Write($sealed,0,$sealed.Length) } finally { $file.Dispose() }
$copy = [Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes($dest),$null,'CurrentUser')
if (![Linq.Enumerable]::SequenceEqual[byte]($bytes,$copy)) { throw 'Backup non verificato' }
Write-Output "Copia privata verificata: $dest"
Write-Output "Documenti $($documents.Count), identità $($accounts.Count), proprietario attivo, indici $($snapshot.indexes.Count)."
