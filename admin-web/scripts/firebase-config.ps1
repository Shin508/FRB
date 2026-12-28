# Eseguire dalla directory del portale con PowerShell 7.
$ErrorActionPreference = 'Stop'
$cfg=(npx -y firebase-tools@latest apps:sdkconfig WEB '1:743703127873:web:1b11c3869291b89ff1e3c0' --project frb-francesco-redi --json | ConvertFrom-Json).result.sdkConfig
if ($cfg.projectId -ne 'frb-francesco-redi' -or -not $cfg.apiKey) {throw 'Verificare il formato SDK'}
New-Item -ItemType Directory -Force src/config | Out-Null
$cfg | Select-Object apiKey,authDomain,projectId,appId,messagingSenderId | ConvertTo-Json | Set-Content -Encoding utf8NoBOM src/config/firebase.local.json
$cfg | Select-Object projectId,authDomain,appId
