# MyT Studio - Context Menu Studio : server.ps1
# Local HTTP server (localhost only) + JSON API + static web UI.
param([int]$Port = 8781, [switch]$NoBrowser)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'core.ps1')

# First run: remember the menu exactly as it is now = the default to restore later.
try { [void](Initialize-Baseline) } catch { }

$appVersion = '0.4.1'
$webRoot = Join-Path $PSScriptRoot 'web'

function Test-PortFree([int]$p) {
    try {
        $t = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, $p)
        $t.Start(); $t.Stop()
        return $true
    } catch { return $false }
}

function Send-Bytes($ctx, [byte[]]$bytes, [string]$ctype, [int]$code = 200) {
    try {
        $ctx.Response.StatusCode = $code
        $ctx.Response.ContentType = $ctype
        $ctx.Response.ContentLength64 = $bytes.Length
        $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length)
        $ctx.Response.Close()
    } catch { }
}

function Send-Json($ctx, $obj, [int]$code = 200) {
    $json = $obj | ConvertTo-Json -Depth 8 -Compress
    if ($null -eq $json) { $json = 'null' }
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    Send-Bytes $ctx $bytes 'application/json; charset=utf-8' $code
}

function Read-Body($ctx) {
    $sr = New-Object System.IO.StreamReader($ctx.Request.InputStream, [System.Text.Encoding]::UTF8)
    $txt = $sr.ReadToEnd()
    $sr.Close()
    if ([string]::IsNullOrWhiteSpace($txt)) { return $null }
    try { return ($txt | ConvertFrom-Json) } catch { return $null }
}

function Get-AdminFlag {
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        $p = New-Object Security.Principal.WindowsPrincipal($id)
        return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch { return $false }
}

function Test-RunningInstance([int]$p) {
    try {
        $req = [System.Net.WebRequest]::Create('http://localhost:' + $p + '/api/ping')
        $req.Timeout = 1200
        $resp = $req.GetResponse()
        $sr = New-Object System.IO.StreamReader($resp.GetResponseStream(), [System.Text.Encoding]::UTF8)
        $txt = $sr.ReadToEnd(); $sr.Close(); $resp.Close()
        if ($txt -match 'Context Menu Studio') { return $true }
    } catch { }
    return $false
}

# ---- already running? just reopen the page ----
$already = 0
for ($i = 0; $i -lt 20; $i++) {
    $p = $Port + $i
    if (-not (Test-PortFree $p)) {
        if (Test-RunningInstance $p) { $already = $p; break }
    }
}
if ($already -gt 0) {
    if (-not $NoBrowser) { try { Start-Process ('http://localhost:' + $already + '/') } catch { } }
    Write-Host ('ContextMenuStudio already running on http://localhost:' + $already + '/')
    exit 0
}

# ---- pick a free port ----
$chosen = $Port
for ($i = 0; $i -lt 20; $i++) {
    if (Test-PortFree ($Port + $i)) { $chosen = $Port + $i; break }
}

$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add('http://localhost:' + $chosen + '/')
try {
    $listener.Start()
} catch {
    # probably already running
    try { Start-Process ('http://localhost:' + $Port + '/') } catch { }
    exit 0
}

Write-Host ('ContextMenuStudio listening on http://localhost:' + $chosen + '/')

# open the UI in the default browser
if (-not $NoBrowser) {
    try { Start-Process ('http://localhost:' + $chosen + '/') } catch { }
}

$mime = @{
    '.html' = 'text/html; charset=utf-8'
    '.js'   = 'application/javascript; charset=utf-8'
    '.css'  = 'text/css; charset=utf-8'
    '.json' = 'application/json; charset=utf-8'
    '.svg'  = 'image/svg+xml'
    '.png'  = 'image/png'
    '.ico'  = 'image/x-icon'
}

$running = $true
while ($running -and $listener.IsListening) {
    $ctx = $listener.GetContext()
    $req = $ctx.Request
    $path = $req.Url.AbsolutePath
    $method = $req.HttpMethod

    try {
        # Only our own page may call the API: refuse any other Origin or cross-site request.
        $origin = [string]$req.Headers['Origin']
        if ($origin) {
            $okOrigins = @(('http://localhost:' + $chosen), ('http://127.0.0.1:' + $chosen))
            if ($okOrigins -notcontains $origin) { Send-Json $ctx @{ ok = $false; error = 'forbidden origin' } 403; continue }
        }
        $sfs = [string]$req.Headers['Sec-Fetch-Site']
        if ($sfs -and $sfs -ne 'same-origin' -and $sfs -ne 'none') { Send-Json $ctx @{ ok = $false; error = 'forbidden origin' } 403; continue }
        if ($path -eq '/api/ping') {
            Send-Json $ctx @{ ok = $true; name = 'MyT Studio - Context Menu Studio'; version = $appVersion; admin = (Get-AdminFlag); classic = (Get-ClassicMenu); convert = (Get-ConvertInfo) }
            continue
        }

        if ($path -eq '/api/quit' -and $method -eq 'POST') {
            Send-Json $ctx @{ ok = $true }
            $running = $false
            break
        }

        if ($path -eq '/api/scan') {
            $items = Get-FullScan -IncludeHandlers
            $state = Get-State
            $slugSet = @{}
            foreach ($c in @($state.custom)) { if ($c.slug) { $slugSet[[string]$c.slug] = $true } }
            foreach ($it in $items) {
                $mine = $false
                if ($it.hk -eq 'HKCU' -and $it.name -and $slugSet.ContainsKey([string]$it.name)) { $mine = $true }
                if ([string]$it.name -eq 'MyTStudioConvert' -and $it.kind -eq 'verb') { $mine = $true }
                $it['mine'] = $mine
            }
            Send-Json $ctx @{ ok = $true; items = @($items); custom = @($state.custom); changes = @($state.changes); admin = (Get-AdminFlag); classic = (Get-ClassicMenu); convert = (Get-ConvertInfo); baseline = (Get-BaselineInfo); version = $appVersion }
            continue
        }

        if ($path -eq '/api/convert-menu' -and $method -eq 'POST') {
            $b = Read-Body $ctx
            if ($null -eq $b) { Send-Json $ctx @{ ok = $false; error = 'bad body' } 400; continue }
            if ([bool]$b.on) {
                $lbl = 'Convert to'
                if ([string]$b.lang -eq 'ar') { $lbl = ([string][char]0x062A + [char]0x062D + [char]0x0648 + [char]0x064A + [char]0x0644 + ' ' + [char]0x0625 + [char]0x0644 + [char]0x0649) }
                $r = Install-ConvertMenu -label $lbl
                Send-Json $ctx $r
            } else {
                $r = Remove-ConvertMenu
                Send-Json $ctx $r
            }
            continue
        }

        if ($path -eq '/api/classic-menu' -and $method -eq 'POST') {
            $b = Read-Body $ctx
            if ($null -eq $b) { Send-Json $ctx @{ ok = $false; error = 'bad body' } 400; continue }
            $r = Set-ClassicMenu -on ([bool]$b.on) -restart $true
            Send-Json $ctx $r
            continue
        }

        if ($path -eq '/api/hide' -and $method -eq 'POST') {
            $b = Read-Body $ctx
            if ($null -eq $b) { Send-Json $ctx @{ ok = $false; error = 'bad body' } 400; continue }
            $r = Hide-Item -hk ([string]$b.hk) -sub ([string]$b.path) -kind ([string]$b.kind)
            Send-Json $ctx $r
            continue
        }

        if ($path -eq '/api/show' -and $method -eq 'POST') {
            $b = Read-Body $ctx
            if ($null -eq $b) { Send-Json $ctx @{ ok = $false; error = 'bad body' } 400; continue }
            $r = Show-Item -hk ([string]$b.hk) -sub ([string]$b.path) -kind ([string]$b.kind)
            Send-Json $ctx $r
            continue
        }

        if ($path -eq '/api/add' -and $method -eq 'POST') {
            $b = Read-Body $ctx
            if ($null -eq $b) { Send-Json $ctx @{ ok = $false; error = 'bad body' } 400; continue }
            $r = Add-CustomItem -scene ([string]$b.scene) -label ([string]$b.label) -command ([string]$b.command) -icon ([string]$b.icon) -extended ([bool]$b.extended)
            Send-Json $ctx $r
            continue
        }

        if ($path -eq '/api/remove' -and $method -eq 'POST') {
            $b = Read-Body $ctx
            if ($null -eq $b) { Send-Json $ctx @{ ok = $false; error = 'bad body' } 400; continue }
            $r = Remove-CustomItem -slug ([string]$b.slug)
            Send-Json $ctx $r
            continue
        }

        if ($path -eq '/api/restore' -and $method -eq 'POST') {
            $b = Read-Body $ctx
            if ($null -eq $b) { Send-Json $ctx @{ ok = $false; error = 'bad body' } 400; continue }
            $r = Restore-Backup -file ([string]$b.file)
            Send-Json $ctx $r
            continue
        }

        if ($path -eq '/api/reset-default' -and $method -eq 'POST') {
            $b = Read-Body $ctx
            $rs = $true
            if ($null -ne $b -and $null -ne $b.restart) { $rs = [bool]$b.restart }
            $r = Reset-Default -restart $rs
            Send-Json $ctx $r
            continue
        }

        if ($path -eq '/api/state') {
            Send-Json $ctx (Get-State)
            continue
        }

        if ($path -eq '/api/backups') {
            $files = @()
            if (Test-Path -LiteralPath $script:BackupDir) {
                $files = @(Get-ChildItem -LiteralPath $script:BackupDir -Filter '*.json' | Sort-Object LastWriteTime -Descending | ForEach-Object { @{ name = $_.Name; path = $_.FullName; time = $_.LastWriteTime.ToString('s'); size = $_.Length } })
            }
            Send-Json $ctx @{ ok = $true; backups = $files }
            continue
        }

        # ---- static files ----
        $rel = $path.TrimStart('/')
        if ($rel -eq '') { $rel = 'index.html' }
        $rel = $rel -replace '/', '\'
        $full = Join-Path $webRoot $rel
        $webFull = [System.IO.Path]::GetFullPath($webRoot)
        $cand = [System.IO.Path]::GetFullPath($full)
        if (-not $cand.StartsWith($webFull, [System.StringComparison]::OrdinalIgnoreCase)) {
            Send-Bytes $ctx ([System.Text.Encoding]::UTF8.GetBytes('forbidden')) 'text/plain; charset=utf-8' 403
            continue
        }
        if (Test-Path -LiteralPath $cand -PathType Leaf) {
            $ext = [System.IO.Path]::GetExtension($cand).ToLowerInvariant()
            $ct = $mime[$ext]
            if (-not $ct) { $ct = 'application/octet-stream' }
            Send-Bytes $ctx ([System.IO.File]::ReadAllBytes($cand)) $ct 200
        } else {
            Send-Bytes $ctx ([System.Text.Encoding]::UTF8.GetBytes('not found')) 'text/plain; charset=utf-8' 404
        }
    } catch {
        try { Send-Json $ctx @{ ok = $false; error = $_.Exception.Message } 500 } catch { }
    }
}

try { $listener.Stop(); $listener.Close() } catch { }
