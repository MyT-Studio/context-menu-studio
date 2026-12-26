# MyT Studio - Context Menu Studio : core.ps1
# Registry logic for Windows context menu (classic verbs + shell extension handlers).
# English-only (PS 5.1 reads .ps1 without BOM as ANSI). Arabic lives in web/index.html.

Set-StrictMode -Off

$script:AppRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$script:StateDir = Join-Path $script:AppRoot 'state'
$script:BackupDir = Join-Path $script:StateDir 'backups'
$script:StateFile = Join-Path $script:StateDir 'state.json'

if (-not ('Win32.Shlwapi' -as [type])) {
    Add-Type -Namespace Win32 -Name Shlwapi -MemberDefinition @'
[DllImport("shlwapi.dll", CharSet = CharSet.Unicode)]
public static extern int SHLoadIndirectString(string pszSource, System.Text.StringBuilder pszOutBuf, int cchOutBuf, IntPtr ppvReserved);
'@
}

function Get-SceneDefs {
    return @(
        @{ id = 'file';        cls = '*\shell';                                        ext = '*\shellex\ContextMenuHandlers' }
        @{ id = 'allfiles';    cls = 'AllFilesystemObjects\shell';                     ext = 'AllFilesystemObjects\shellex\ContextMenuHandlers' }
        @{ id = 'folder';      cls = 'Directory\shell';                                ext = 'Directory\shellex\ContextMenuHandlers' }
        @{ id = 'bg';          cls = 'Directory\Background\shell';                     ext = 'Directory\Background\shellex\ContextMenuHandlers' }
        @{ id = 'drive';       cls = 'Drive\shell';                                    ext = 'Drive\shellex\ContextMenuHandlers' }
        @{ id = 'folderclass'; cls = 'Folder\shell';                                   ext = 'Folder\shellex\ContextMenuHandlers' }
        @{ id = 'desktop';     cls = 'DesktopBackground\Shell';                        ext = 'DesktopBackground\shellex\ContextMenuHandlers' }
        @{ id = 'thispc';      cls = 'CLSID\{20D04FE0-3AEA-1069-A2D8-08002B30309D}\shell'; ext = 'CLSID\{20D04FE0-3AEA-1069-A2D8-08002B30309D}\shellex\ContextMenuHandlers' }
        @{ id = 'recycle';     cls = 'CLSID\{645FF040-5081-101B-9F08-00AA002F954E}\shell'; ext = 'CLSID\{645FF040-5081-101B-9F08-00AA002F954E}\shellex\ContextMenuHandlers' }
    )
}

$script:ExtIds = @('.zip','.rar','.7z','.pdf','.jpg','.jpeg','.png','.gif','.webp','.bmp','.tif','.tiff','.txt','.md','.docx','.doc','.rtf','.xlsx','.xls','.pptx','.ppt','.mp4','.mov','.mkv','.avi','.webm','.m4v','.mp3','.wav','.m4a','.ps1','.bat','.cmd','.json','.csv','.html','.exe','.lnk')

function Resolve-ProgId([string]$ext) {
    foreach ($hk in @('HKCU', 'HKLM')) {
        $k = Get-RegKey $hk ('Software\Classes\' + $ext) $false
        if ($null -ne $k) {
            $v = Get-KeyValue $k ''
            $k.Close()
            if ($v) { return [string]$v }
        }
    }
    return ''
}

function Get-SceneClassList([string]$sceneId) {
    if ($sceneId.StartsWith('ext:')) {
        $e = $sceneId.Substring(4)
        if ($script:ExtIds -notcontains $e) { return @() }
        $out = @('Software\Classes\SystemFileAssociations\' + $e + '\shell')
        $pr = Resolve-ProgId $e
        if ($pr) { $out += ('Software\Classes\' + $pr + '\shell') }
        return $out
    }
    $def = (Get-SceneDefs) | Where-Object { $_.id -eq $sceneId } | Select-Object -First 1
    if ($null -eq $def) { return @() }
    return @('Software\Classes\' + $def.cls)
}

function Test-ExtAvail([string]$ext) {
    foreach ($hk in @('HKCU', 'HKLM')) {
        $k = Get-RegKey $hk ('Software\Classes\' + $ext) $false
        if ($null -ne $k) { $k.Close(); return $true }
    }
    return $false
}

function Get-HiveRoot([string]$hk) {
    if ($hk -eq 'HKLM') { return [Microsoft.Win32.Registry]::LocalMachine }
    return [Microsoft.Win32.Registry]::CurrentUser
}

function Get-RegKey([string]$hk, [string]$sub, [bool]$writable) {
    $root = Get-HiveRoot $hk
    return $root.OpenSubKey($sub, $writable)
}

# Resolve "@shell32.dll,-8506" style resource strings; fall back to raw text.
function Resolve-Indirect([string]$s) {
    if ([string]::IsNullOrWhiteSpace($s)) { return '' }
    $t = $s.Trim()
    if (-not ($t.StartsWith('@') -or $t.Contains(','))) { return $t }
    try {
        $sb = New-Object System.Text.StringBuilder 512
        $hr = [Win32.Shlwapi]::SHLoadIndirectString($t, $sb, 512, [IntPtr]::Zero)
        if ($hr -eq 0 -and $sb.Length -gt 0) { return $sb.ToString() }
    } catch { }
    if ($t.StartsWith('@')) { return ($t -replace '^@[^,]+,', '') }
    return $t
}

function Get-KeyValue([Microsoft.Win32.RegistryKey]$k, [string]$name) {
    if ($null -eq $k) { return $null }
    $v = $k.GetValue($name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    if ($null -eq $v) { return $null }
    if ($v -is [array]) { return ($v -join ' ') }
    return [string]$v
}

function Test-CanWrite([string]$hk, [string]$sub) {
    if ($hk -ne 'HKCU') {
        try {
            $id = [Security.Principal.WindowsIdentity]::GetCurrent()
            $p = New-Object Security.Principal.WindowsPrincipal($id)
            if (-not $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { return $false }
        } catch { return $false }
    }
    try {
        $k = Get-RegKey $hk $sub $true
        if ($null -eq $k) { return $false }
        $k.Close()
        return $true
    } catch { return $false }
}

function Get-BlockedSet {
    # CLSIDs blocked per-user or machine-wide under Shell Extensions\Blocked
    $set = @{}
    foreach ($hk in @('HKCU', 'HKLM')) {
        $k = Get-RegKey $hk 'Software\Microsoft\Windows\CurrentVersion\Shell Extensions\Blocked' $false
        if ($null -ne $k) {
            foreach ($n in $k.GetValueNames()) {
                if ($n) { $set[$n.ToUpperInvariant()] = $hk }
            }
            $k.Close()
        }
    }
    return $set
}

function Get-ApprovedNames {
    $map = @{}
    $k = Get-RegKey 'HKLM' 'Software\Microsoft\Windows\CurrentVersion\Shell Extensions\Approved' $false
    if ($null -ne $k) {
        foreach ($n in $k.GetValueNames()) {
            if ($n) { $map[$n.ToUpperInvariant()] = (Get-KeyValue $k $n) }
        }
        $k.Close()
    }
    return $map
}

function Get-SceneItems([string]$sceneId, [switch]$IncludeHandlers) {
    $def = (Get-SceneDefs) | Where-Object { $_.id -eq $sceneId } | Select-Object -First 1
    $classes = @(Get-SceneClassList $sceneId)
    if ($null -eq $def -and $classes.Count -eq 0) { return @() }
    $items = New-Object System.Collections.ArrayList

    foreach ($hk in @('HKCU', 'HKLM')) {
        # ---- classic verbs ----
        foreach ($csub in $classes) {
            $sub = $csub
            $k = Get-RegKey $hk $sub $false
            if ($null -eq $k) { continue }
            $names = $k.GetSubKeyNames()
            $k.Close()
            foreach ($n in $names) {
                $full = $sub + '\' + $n
                $ik = Get-RegKey $hk $full $false
                if ($null -eq $ik) { continue }
                $defVal = Get-KeyValue $ik ''
                $muiverb = Get-KeyValue $ik 'MUIVerb'
                $label = ''
                if ($muiverb) { $label = Resolve-Indirect $muiverb }
                elseif ($defVal) { $label = Resolve-Indirect $defVal }
                $icon = Get-KeyValue $ik 'Icon'
                $cmdK = $ik.OpenSubKey('command', $false)
                $cmd = ''
                if ($null -ne $cmdK) { $cmd = Get-KeyValue $cmdK ''; $cmdK.Close() }
                $hasSub = [bool]($ik.OpenSubKey('shell', $false))
                $hasSub2 = [bool]$ik.GetValue('SubCommands', $null)
                $ext = ($null -ne $ik.GetValue('Extended', $null))
                $ld = ($null -ne $ik.GetValue('LegacyDisable', $null))
                $pao = ($null -ne $ik.GetValue('ProgrammaticAccessOnly', $null))
                $ik.Close()
                if (-not $label) { $label = $n }
                $canWrite = Test-CanWrite $hk $full
                [void]$items.Add(@{
                    id = ($hk + '|verb|' + $sub + '|' + $n)
                    scene = $sceneId
                    kind = 'verb'
                    hk = $hk
                    path = $full
                    name = $n
                    label = $label
                    raw = $n
                    cmd = $cmd
                    icon = $icon
                    sub = [bool]($hasSub -or $hasSub2)
                    extended = $ext
                    hidden = ($ld -or $pao)
                    locked = ($hk -eq 'HKLM' -and ($ld -or $pao))
                    blocked = $false
                    clsid = ''
                    canWrite = $canWrite
                })
            }
        }

        # ---- shell extension handlers (fixed scenes only) ----
        if ($IncludeHandlers -and $null -ne $def) {
            $esub = 'Software\Classes\' + $def.ext
            $ek = Get-RegKey $hk $esub $false
            if ($null -ne $ek) {
                $en = $ek.GetSubKeyNames()
                $ek.Close()
                $approved = Get-ApprovedNames
                $blocked = Get-BlockedSet
                foreach ($n in $en) {
                    $full = $esub + '\' + $n
                    $hk2 = Get-RegKey $hk $full $false
                    if ($null -eq $hk2) { continue }
                    $defval = Get-KeyValue $hk2 ''
                    $hk2.Close()
                    $guidRe = '^\{[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\}$'
                    $clsid = ''
                    if ($n -match $guidRe) { $clsid = $n }
                    elseif ($defval -and ($defval.Trim() -match $guidRe)) { $clsid = $defval.Trim() }
                    $cguid = $clsid.Trim().ToUpperInvariant()
                    $lbl = ''
                    if ($cguid -and $approved.ContainsKey($cguid)) { $lbl = $approved[$cguid] }
                    if (-not $lbl -and $cguid) {
                        $ck = Get-RegKey 'HKLM' ('Software\Classes\CLSID\' + $clsid) $false
                        if ($null -ne $ck) { $lbl = Get-KeyValue $ck ''; $ck.Close() }
                    }
                    if (-not $lbl -and $defval -and -not ($defval.Trim() -match $guidRe)) { $lbl = $defval }
                    if (-not $lbl) { $lbl = $n }
                    [void]$items.Add(@{
                        id = ($hk + '|handler|' + $def.ext + '|' + $n)
                        scene = $sceneId
                        kind = 'handler'
                        hk = $hk
                        path = $full
                        name = $n
                        label = $lbl
                        raw = $n
                        cmd = ''
                        icon = ''
                        sub = $false
                        extended = $false
                        hidden = $blocked.ContainsKey($cguid)
                        locked = $false
                        blocked = $blocked.ContainsKey($cguid)
                        clsid = $clsid
                        canWrite = $true
                    })
                }
            }
        }
    }

    $sorted = @($items | Sort-Object @{ Expression = { $_.kind } }, @{ Expression = { $_.label } })
    return @(Add-HkcuOverrides $sorted)
}

# Per-user override pass: HKCU wins over HKLM for the same verb name, and a
# non-admin user can still hide an HKLM verb by writing a LegacyDisable stub
# under HKCU with the same path.
function Add-HkcuOverrides($items) {
    $hkcuByPath = @{}
    foreach ($it in $items) {
        if ($it.hk -eq 'HKCU' -and $it.kind -eq 'verb') { $hkcuByPath[[string]$it.path] = $it }
    }
    # an HKCU verb with no command and no subcommands is a disable stub (not a real verb)
    $stubPaths = @{}
    foreach ($k in $hkcuByPath.Keys) {
        $v = $hkcuByPath[$k]
        if ((-not $v.cmd) -and (-not $v.sub)) { $stubPaths[$k] = $true }
    }
    $out = New-Object System.Collections.ArrayList
    foreach ($it in $items) {
        if ($it.kind -eq 'verb' -and $it.hk -eq 'HKCU' -and $stubPaths.ContainsKey([string]$it.path)) {
            continue
        }
        if ($it.kind -eq 'verb' -and $it.hk -eq 'HKLM') {
            if ($hkcuByPath.ContainsKey([string]$it.path)) {
                if ($stubPaths.ContainsKey([string]$it.path)) {
                    $it.hidden = $true
                    $it.canWrite = $true
                    $it['override'] = $true
                    [void]$out.Add($it)
                    continue
                }
                continue
            }
            $ov = Get-RegKey 'HKCU' ([string]$it.path) $false
            if ($null -ne $ov) {
                if ($null -ne $ov.GetValue('LegacyDisable', $null)) { $it.hidden = $true }
                if ($null -ne $ov.GetValue('ProgrammaticAccessOnly', $null)) { $it.hidden = $true }
                $ov.Close()
            }
            $it.canWrite = $true
            $it['override'] = $true
        }
        [void]$out.Add($it)
    }
    return @($out)
}

function Get-FullScan([switch]$IncludeHandlers) {
    $all = New-Object System.Collections.ArrayList
    foreach ($d in Get-SceneDefs) {
        $list = Get-SceneItems -sceneId $d.id -IncludeHandlers:$IncludeHandlers
        foreach ($it in $list) { [void]$all.Add($it) }
    }
    foreach ($e in $script:ExtIds) {
        if (Test-ExtAvail $e) {
            $list = Get-SceneItems -sceneId ('ext:' + $e) -IncludeHandlers:$IncludeHandlers
            foreach ($it in $list) { [void]$all.Add($it) }
        }
    }
    return @($all)
}

# ---------------- state ----------------

function Get-State {
    if (Test-Path -LiteralPath $script:StateFile) {
        try {
            $raw = [System.IO.File]::ReadAllText($script:StateFile, [System.Text.Encoding]::UTF8)
            $o = $raw | ConvertFrom-Json
            if ($null -ne $o) { return $o }
        } catch { }
    }
    return [pscustomobject]@{ version = 1; custom = @(); changes = @() }
}

function Save-State($state) {
    if (-not (Test-Path -LiteralPath $script:StateDir)) { [void](New-Item -ItemType Directory -Path $script:StateDir -Force) }
    $json = $state | ConvertTo-Json -Depth 8
    [System.IO.File]::WriteAllText($script:StateFile, $json, (New-Object System.Text.UTF8Encoding($false)))
}

function Get-Stamp { return (Get-Date).ToString('yyyyMMdd-HHmmss') }

function Get-KeyTree([string]$hk, [string]$sub) {
    $k = Get-RegKey $hk $sub $false
    if ($null -eq $k) { return $null }
    $node = @{ path = $sub; values = @(); subs = @() }
    foreach ($vn in $k.GetValueNames()) {
        $kind = ([Microsoft.Win32.RegistryValueKind]$k.GetValueKind($vn)).ToString()
        $val = $k.GetValue($vn, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        if ($kind -eq 'Binary') { $val = [Convert]::ToBase64String([byte[]]$val) }
        elseif ($val -is [array]) { $val = @($val) }
        $node.values += @{ name = $vn; kind = $kind; data = $val }
    }
    foreach ($sn in $k.GetSubKeyNames()) {
        $child = Get-KeyTree $hk ($sub + '\' + $sn)
        if ($null -ne $child) { $node.subs += $child }
    }
    $k.Close()
    return $node
}

function Write-KeyTree($root, $node) {
    $path = [string]$node.path
    $k = $root.CreateSubKey($path)
    if ($null -eq $k) { return $false }
    foreach ($v in @($node.values)) {
        if ($null -eq $v) { continue }
        $kind = [Microsoft.Win32.RegistryValueKind]([string]$v.kind)
        $data = $v.data
        if ([string]$v.kind -eq 'Binary') { $data = [Convert]::FromBase64String([string]$data) }
        elseif ([string]$v.kind -eq 'MultiString') { $data = @($v.data) }
        $k.SetValue([string]$v.name, $data, $kind)
    }
    $k.Close()
    foreach ($c in @($node.subs)) { if ($null -ne $c) { Write-KeyTree $root $c | Out-Null } }
    return $true
}

function Backup-Key([string]$hk, [string]$sub) {
    if (-not (Test-Path -LiteralPath $script:BackupDir)) { [void](New-Item -ItemType Directory -Path $script:BackupDir -Force) }
    $slug = ($sub -replace '[^A-Za-z0-9]+', '_')
    if ($slug.Length -gt 70) { $slug = $slug.Substring(0, 70) }
    $file = Join-Path $script:BackupDir ((Get-Stamp) + '_' + $hk + '_' + $slug + '.json')
    $tree = Get-KeyTree $hk $sub
    $obj = @{ hk = $hk; sub = $sub; time = (Get-Date).ToString('s'); tree = $tree }
    $json = $obj | ConvertTo-Json -Depth 20
    [System.IO.File]::WriteAllText($file, $json, (New-Object System.Text.UTF8Encoding($false)))
    return @{ ok = (Test-Path -LiteralPath $file); file = $file; code = 0 }
}

function Restore-Backup([string]$file) {
    if (-not (Test-Path -LiteralPath $file)) { return @{ ok = $false; error = 'no such backup' } }
    try {
        $raw = [System.IO.File]::ReadAllText($file, [System.Text.Encoding]::UTF8)
        $obj = $raw | ConvertFrom-Json
        $hk = [string]$obj.hk
        $sub = [string]$obj.sub
        if ($hk -ne 'HKCU' -and $hk -ne 'HKLM') { return @{ ok = $false; error = 'bad backup hive' } }
        # safety copy of the current state first
        $pre = Backup-Key $hk $sub
        $root = Get-HiveRoot $hk
        try { $root.DeleteSubKeyTree($sub, $false) } catch { }
        $tree = $obj.tree
        if ($null -ne $tree) {
            $tree.path = $sub
            Write-KeyTree $root $tree | Out-Null
        }
        return @{ ok = $true; safety = $pre.file }
    } catch {
        return @{ ok = $false; error = $_.Exception.Message }
    }
}

function Add-Change($state, [hashtable]$entry) {
    $list = @($state.changes)
    $list += [pscustomobject]$entry
    $state.changes = $list
    Save-State $state
}

function Assert-AllowedVerbPath([string]$hk, [string]$sub) {
    if ($hk -ne 'HKCU' -and $hk -ne 'HKLM') { return $false }
    $prefixes = @()
    foreach ($d in Get-SceneDefs) { $prefixes += ('Software\Classes\' + $d.cls + '\') }
    foreach ($e in $script:ExtIds) {
        foreach ($c in @(Get-SceneClassList ('ext:' + $e))) { $prefixes += ($c + '\') }
    }
    foreach ($p in $prefixes) {
        if ($sub.StartsWith($p, [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

function Assert-AllowedHandlerPath([string]$hk, [string]$sub) {
    if ($hk -ne 'HKCU' -and $hk -ne 'HKLM') { return $false }
    foreach ($d in Get-SceneDefs) {
        $prefix = 'Software\Classes\' + $d.ext + '\'
        if ($sub.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

function Hide-Item([string]$hk, [string]$sub, [string]$kind) {
    $state = Get-State
    if ($kind -eq 'verb') {
        if (-not (Assert-AllowedVerbPath $hk $sub)) { return @{ ok = $false; error = 'path not allowed' } }
        if (-not (Test-CanWrite $hk $sub)) {
            # HKLM verb without admin: write a per-user stub with the same path (HKCU wins)
            if ($hk -ne 'HKLM') { return @{ ok = $false; error = 'needs admin' } }
            $bk0 = Backup-Key 'HKCU' $sub
            if (-not $bk0.ok) { return @{ ok = $false; error = 'backup failed' } }
            $root = Get-HiveRoot 'HKCU'
            $ov = $root.CreateSubKey($sub)
            if ($null -eq $ov) { return @{ ok = $false; error = 'key not writable' } }
            if ($null -eq $ov.GetValue('LegacyDisable', $null)) {
                $ov.SetValue('LegacyDisable', '', [Microsoft.Win32.RegistryValueKind]::String)
            }
            $ov.Close()
            Add-Change $state @{ time = (Get-Date).ToString('s'); action = 'hide-verb-override'; hk = 'HKCU'; path = $sub; value = 'LegacyDisable'; prev = $null; backup = $bk0.file }
            return @{ ok = $true; mode = 'override' }
        }
        $bk = Backup-Key $hk $sub
        if (-not $bk.ok) { return @{ ok = $false; error = 'backup failed' } }
        $k = Get-RegKey $hk $sub $true
        if ($null -eq $k) { return @{ ok = $false; error = 'key not writable' } }
        $prev = $k.GetValue('LegacyDisable', $null)
        $k.SetValue('LegacyDisable', '', [Microsoft.Win32.RegistryValueKind]::String)
        $k.Close()
        Add-Change $state @{ time = (Get-Date).ToString('s'); action = 'hide-verb'; hk = $hk; path = $sub; value = 'LegacyDisable'; prev = $(if ($null -eq $prev) { $null } else { [string]$prev }); backup = $bk.file }
        return @{ ok = $true }
    }
    if ($kind -eq 'handler') {
        if (-not (Assert-AllowedHandlerPath $hk $sub)) { return @{ ok = $false; error = 'path not allowed' } }
        $vk = Get-RegKey $hk $sub $false
        if ($null -eq $vk) { return @{ ok = $false; error = 'handler key missing' } }
        $clsid = Get-KeyValue $vk ''
        $vk.Close()
        if (-not $clsid) { return @{ ok = $false; error = 'no clsid' } }
        $parent = 'Software\Microsoft\Windows\CurrentVersion\Shell Extensions\Blocked'
        $bk = Backup-Key 'HKCU' $parent
        $k = Get-HiveRoot 'HKCU'
        $bk2 = $k.CreateSubKey($parent)
        $bk2.SetValue($clsid, '', [Microsoft.Win32.RegistryValueKind]::String)
        $bk2.Close()
        Add-Change $state @{ time = (Get-Date).ToString('s'); action = 'hide-handler'; hk = 'HKCU'; path = $parent; value = $clsid; prev = $null; backup = $bk.file }
        return @{ ok = $true }
    }
    return @{ ok = $false; error = 'unknown kind' }
}

function Show-Item([string]$hk, [string]$sub, [string]$kind) {
    $state = Get-State
    if ($kind -eq 'verb') {
        if (-not (Assert-AllowedVerbPath $hk $sub)) { return @{ ok = $false; error = 'path not allowed' } }
        $hkcu = Get-RegKey 'HKCU' $sub $true
        if ($null -eq $hkcu) { return @{ ok = $false; error = 'nothing to show' } }
        $hasCmd = $null -ne $hkcu.OpenSubKey('command', $false)
        if (-not $hasCmd) {
            # HKCU key holds only our hide stub -> remove it entirely
            $hkcu.Close()
            try { (Get-HiveRoot 'HKCU').DeleteSubKeyTree($sub, $false) } catch { }
            return @{ ok = $true; mode = 'override-removed' }
        }
        $hkcu.DeleteValue('LegacyDisable', $false)
        $hkcu.DeleteValue('ProgrammaticAccessOnly', $false)
        $hkcu.Close()
        return @{ ok = $true }
    }
    if ($kind -eq 'handler') {
        $vk = Get-RegKey $hk $sub $false
        if ($null -eq $vk) { return @{ ok = $false; error = 'handler key missing' } }
        $clsid = Get-KeyValue $vk ''
        $vk.Close()
        $parent = 'Software\Microsoft\Windows\CurrentVersion\Shell Extensions\Blocked'
        $k = Get-RegKey 'HKCU' $parent $true
        if ($null -ne $k) {
            $k.DeleteValue($clsid, $false)
            $k.Close()
        }
        return @{ ok = $true }
    }
    return @{ ok = $false; error = 'unknown kind' }
}

function Add-CustomItem([string]$scene, [string]$label, [string]$command, [string]$icon, [bool]$extended) {
    if (-not $label -or -not $command) { return @{ ok = $false; error = 'label and command required' } }
    $def = (Get-SceneDefs) | Where-Object { $_.id -eq $scene } | Select-Object -First 1
    if ($null -eq $def) { return @{ ok = $false; error = 'unknown scene' } }
    $slug = 'MyTStudio.' + (($label -replace '[^A-Za-z0-9\u0600-\u06FF]+', '_'))
    if ($slug.Length -gt 60) { $slug = $slug.Substring(0, 60) }
    $sub = 'Software\Classes\' + $def.cls + '\' + $slug
    $root = Get-HiveRoot 'HKCU'
    $k = $root.CreateSubKey($sub)
    if ($null -eq $k) { return @{ ok = $false; error = 'cannot create key' } }
    $k.SetValue('MUIVerb', $label, [Microsoft.Win32.RegistryValueKind]::String)
    if ($icon) { $k.SetValue('Icon', $icon, [Microsoft.Win32.RegistryValueKind]::String) }
    if ($extended) { $k.SetValue('Extended', '', [Microsoft.Win32.RegistryValueKind]::String) }
    $ck = $k.CreateSubKey('command')
    $ck.SetValue('', $command, [Microsoft.Win32.RegistryValueKind]::String)
    $ck.Close()
    $k.Close()
    $state = Get-State
    $list = @($state.custom)
    $list += [pscustomobject]@{ slug = $slug; scene = $scene; label = $label; command = $command; icon = $icon; extended = $extended; created = (Get-Date).ToString('s') }
    $state.custom = $list
    Save-State $state
    return @{ ok = $true; slug = $slug }
}

function Remove-CustomItem([string]$slug) {
    $state = Get-State
    $found = @($state.custom) | Where-Object { $_.slug -eq $slug } | Select-Object -First 1
    if ($null -eq $found) { return @{ ok = $false; error = 'not ours' } }
    $def = (Get-SceneDefs) | Where-Object { $_.id -eq $found.scene } | Select-Object -First 1
    $sub = 'Software\Classes\' + $def.cls + '\' + $slug
    $bk = Backup-Key 'HKCU' $sub
    $root = Get-HiveRoot 'HKCU'
    $root.DeleteSubKeyTree($sub, $false)
    $state.custom = @(@($state.custom) | Where-Object { $_.slug -ne $slug })
    Save-State $state
    return @{ ok = $true }
}

# ---- classic context menu (Windows 11: skip "Show more options") ----
# Two per-user CLSIDs turn off the new compact menu. Fully reversible (delete the keys).
$script:ClassicGuids = @('{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}', '{51668040-5e31-4023-bbe3-149163bd80f1}')

function Get-ClassicMenu {
    foreach ($g in $script:ClassicGuids) {
        $sub = 'Software\Classes\CLSID\' + $g + '\InprocServer32'
        try {
            $k = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($sub)
            if ($null -eq $k) { return $false }
            $v = $k.GetValue('')
            $k.Close()
            if ($null -eq $v -or [string]$v -ne '') { return $false }
        } catch { return $false }
    }
    return $true
}

function Restart-Explorer {
    try {
        Get-Process explorer -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 900
        Start-Process 'explorer.exe'
        Start-Sleep -Milliseconds 1200
        return $true
    } catch { return $false }
}

function Set-ClassicMenu([bool]$on, [bool]$restart = $true) {
    $state = Get-State
    try {
        foreach ($g in $script:ClassicGuids) {
            $base = 'Software\Classes\CLSID\' + $g
            if ($on) {
                $k = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($base + '\InprocServer32')
                $k.SetValue('', '', [Microsoft.Win32.RegistryValueKind]::String)
                $k.Close()
            } else {
                try { [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($base, $false) } catch { }
            }
        }
        $entry = @{ at = (Get-Date).ToString('s'); action = 'classic-menu'; on = $on; backup = $null }
        Add-Change $state $entry
        Save-State $state
    } catch {
        return @{ ok = $false; error = $_.Exception.Message }
    }
    $did = $false
    if ($restart) { $did = Restart-Explorer }
    return @{ ok = $true; on = (Get-ClassicMenu); restarted = $did }
}



# ============ Convert-to submenu ============



$script:ConvertVerb = 'MyTStudioConvert'

$script:ConvertLabels = @{ png = 'PNG'; jpg = 'JPG'; bmp = 'BMP'; gif = 'GIF'; tif = 'TIFF'; webp = 'WebP'; pdf = 'PDF'; csv = 'CSV'; mp3 = 'MP3'; wav = 'WAV' }

$script:ConvertOrder = @('png', 'jpg', 'webp', 'pdf', 'mp3', 'wav', 'csv', 'gif', 'bmp', 'tif')



function Test-ConvertEngine([string]$name) {

    if ($name -eq 'image') { return $true }

    if ($name -eq 'ffmpeg') {

        if ($null -ne (Get-Command 'ffmpeg.exe' -ErrorAction SilentlyContinue)) { return $true }

        if (Test-Path -LiteralPath (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links\ffmpeg.exe')) { return $true }

        $pkg = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'

        if (Test-Path -LiteralPath $pkg) {

            $f = Get-ChildItem -LiteralPath $pkg -Recurse -Filter 'ffmpeg.exe' -ErrorAction SilentlyContinue | Select-Object -First 1

            if ($null -ne $f) { return $true }

        }

        return $false

    }

    $prog = ''

    if ($name -eq 'word') { $prog = 'Word.Application' }

    elseif ($name -eq 'powerpoint') { $prog = 'PowerPoint.Application' }

    elseif ($name -eq 'excel') { $prog = 'Excel.Application' }

    if (-not $prog) { return $false }

    try { return ($null -ne [Type]::GetTypeFromProgID($prog)) } catch { return $false }

}



function Get-ConvertLayout {

    $list = New-Object System.Collections.ArrayList

    foreach ($e in @('.jpg', '.jpeg', '.png', '.bmp', '.gif', '.tif', '.tiff')) {

        $ts = @()

        foreach ($t in @('png', 'jpg', 'webp', 'pdf', 'gif', 'bmp', 'tif')) {

            if (($e -eq '.jpg' -or $e -eq '.jpeg') -and $t -eq 'jpg') { continue }

            if (($e -eq '.tif' -or $e -eq '.tiff') -and $t -eq 'tif') { continue }

            if ($e -eq '.png' -and $t -eq 'png') { continue }

            if ($e -eq '.bmp' -and $t -eq 'bmp') { continue }

            if ($e -eq '.gif' -and $t -eq 'gif') { continue }

            $ts += $t

        }

        [void]$list.Add(@{ ext = $e; engine = 'image'; targets = $ts })

    }

    [void]$list.Add(@{ ext = '.webp'; engine = 'ffmpeg'; targets = @('png', 'jpg', 'pdf') })

    foreach ($e in @('.doc', '.docx', '.rtf', '.txt')) { [void]$list.Add(@{ ext = $e; engine = 'word'; targets = @('pdf') }) }

    foreach ($e in @('.ppt', '.pptx')) { [void]$list.Add(@{ ext = $e; engine = 'powerpoint'; targets = @('pdf') }) }

    foreach ($e in @('.xls', '.xlsx')) { [void]$list.Add(@{ ext = $e; engine = 'excel'; targets = @('pdf', 'csv') }) }

    foreach ($e in @('.mp4', '.mov', '.mkv', '.avi', '.webm', '.m4v')) { [void]$list.Add(@{ ext = $e; engine = 'ffmpeg'; targets = @('mp3', 'wav', 'gif') }) }

    [void]$list.Add(@{ ext = '.mp3'; engine = 'ffmpeg'; targets = @('wav') })

    [void]$list.Add(@{ ext = '.wav'; engine = 'ffmpeg'; targets = @('mp3') })

    [void]$list.Add(@{ ext = '.m4a'; engine = 'ffmpeg'; targets = @('mp3', 'wav') })

    return $list

}



function Get-ConvertEngines {

    return @{ image = $true; ffmpeg = (Test-ConvertEngine 'ffmpeg'); word = (Test-ConvertEngine 'word'); powerpoint = (Test-ConvertEngine 'powerpoint'); excel = (Test-ConvertEngine 'excel') }

}



function Get-ConvertPlan {

    $have = Get-ConvertEngines

    $plan = New-Object System.Collections.ArrayList

    foreach ($e in (Get-ConvertLayout)) {

        if (-not $have[$e.engine]) { continue }

        $ts = @()

        foreach ($t in $e.targets) {

            if ($t -eq 'webp' -and -not $have['ffmpeg']) { continue }

            $ts += $t

        }

        if ($ts.Count -gt 0) { [void]$plan.Add(@{ ext = $e.ext; engine = $e.engine; targets = $ts }) }

    }

    return $plan

}



function Get-ConvertKey([string]$ext) {

    return ('Software\Classes\SystemFileAssociations\' + $ext + '\shell\' + $script:ConvertVerb)

}



function Get-ConvertInfo {

    $plan = @(Get-ConvertPlan)

    $have = Get-ConvertEngines

    $inst = 0

    foreach ($e in $plan) {

        try {

            $k = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey((Get-ConvertKey $e.ext))

            if ($null -ne $k) { $inst++; $k.Close() }

        } catch { }

    }

    $total = 0

    foreach ($e in (Get-ConvertLayout)) { $total++ }

    return @{ available = $plan.Count; installed = $inst; theoretical = $total; engines = $have }

}



function Install-ConvertMenu([string]$label) {

    $ps1 = Join-Path $script:AppRoot 'bin\convert.ps1'

    if (-not (Test-Path -LiteralPath $ps1)) { return @{ ok = $false; error = 'convert engine missing' } }

    if (-not $label) { $label = 'Convert to' }

    $icon = Join-Path $script:AppRoot 'web\icon.ico'

    $n = 0

    foreach ($e in @(Get-ConvertPlan)) {

        $base = Get-ConvertKey $e.ext

        $k = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($base)

        if ($null -eq $k) { continue }

        $k.SetValue('MUIVerb', $label, [Microsoft.Win32.RegistryValueKind]::String)

        $k.SetValue('SubCommands', '', [Microsoft.Win32.RegistryValueKind]::String)

        if (Test-Path -LiteralPath $icon) { $k.SetValue('Icon', $icon, [Microsoft.Win32.RegistryValueKind]::String) }

        $k.Close()

        $sub = $base + '\shell'

        try { [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($sub, $false) } catch { }

        $ordered = @($e.targets | Sort-Object { $script:ConvertOrder.IndexOf([string]$_) })

        $ix = 0

        foreach ($t in $ordered) {

            $ix++

            $nm = ('{0:d2}_{1}' -f $ix, $t)

            $ck = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($sub + '\' + $nm)

            $ck.SetValue('MUIVerb', [string]$script:ConvertLabels[[string]$t], [Microsoft.Win32.RegistryValueKind]::String)

            $ck.Close()

            $cmd = 'powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $ps1 + '" -Target ' + $t + ' -Path "%1"'

            $ckk = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($sub + '\' + $nm + '\command')

            $ckk.SetValue('', $cmd, [Microsoft.Win32.RegistryValueKind]::String)

            $ckk.Close()

        }

        $n++

    }

    return @{ ok = $true; installed = $n }

}



function Remove-ConvertMenu {

    $n = 0

    foreach ($e in @(Get-ConvertLayout)) {

        $base = Get-ConvertKey $e.ext

        $present = $false

        try {

            $k = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($base)

            if ($null -ne $k) { $present = $true; $k.Close() }

        } catch { }

        if ($present) {

            try {

                [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($base, $false)

                $n++

            } catch { }

        }

    }

    return @{ ok = $true; removed = $n }

}


# ---------------- default baseline (first-run snapshot) ----------------

$script:BaselineFile = Join-Path $script:StateDir 'baseline.json'

function Get-Baseline {
    if (Test-Path -LiteralPath $script:BaselineFile) {
        try {
            $raw = [System.IO.File]::ReadAllText($script:BaselineFile, [System.Text.Encoding]::UTF8)
            $o = $raw | ConvertFrom-Json
            if ($null -ne $o) { return $o }
        } catch { }
    }
    return $null
}

function Get-BaselineInfo {
    $b = Get-Baseline
    if ($null -eq $b) { return @{ exists = $false; created = ''; items = 0 } }
    return @{ exists = $true; created = [string]$b.created; items = @($b.items).Count }
}

# Records the menu exactly as it is the first time the tool runs.
function Initialize-Baseline {
    $b = Get-Baseline
    if ($null -ne $b) { return $b }
    $items = New-Object System.Collections.ArrayList
    foreach ($it in @(Get-FullScan -IncludeHandlers)) {
        [void]$items.Add([pscustomobject]@{
            id = [string]$it.id
            hk = [string]$it.hk
            path = [string]$it.path
            kind = [string]$it.kind
            name = [string]$it.name
            hidden = [bool]$it.hidden
        })
    }
    $blocked = New-Object System.Collections.ArrayList
    foreach ($n in @((Get-BlockedSet).Keys)) { [void]$blocked.Add([string]$n) }
    $obj = [pscustomobject]@{
        v = 1
        created = (Get-Date).ToString('s')
        classic = [bool](Get-ClassicMenu)
        blocked = @($blocked)
        items = @($items)
    }
    if (-not (Test-Path -LiteralPath $script:StateDir)) { [void](New-Item -ItemType Directory -Path $script:StateDir -Force) }
    [System.IO.File]::WriteAllText($script:BaselineFile, ($obj | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding($false)))
    return $obj
}

# Puts the menu back the way it was when the tool first ran.
function Reset-Default([bool]$restart = $true) {
    $base = Get-Baseline
    if ($null -eq $base) { return @{ ok = $false; error = 'no baseline' } }
    $state = Get-State
    $notes = New-Object System.Collections.ArrayList
    $fails = New-Object System.Collections.ArrayList

    # safety copy of the current state file
    try {
        if (Test-Path -LiteralPath $script:StateFile) {
            if (-not (Test-Path -LiteralPath $script:BackupDir)) { [void](New-Item -ItemType Directory -Path $script:BackupDir -Force) }
            Copy-Item -LiteralPath $script:StateFile -Destination (Join-Path $script:BackupDir ('reset-' + (Get-Stamp) + '-state.json')) -Force
        }
    } catch { }

    # 1) the "Convert to" submenu
    try { $rc = Remove-ConvertMenu; [void]$notes.Add('convert:' + [string]$rc.removed) } catch { [void]$fails.Add('convert') }

    # 2) options that were added
    foreach ($c in @($state.custom)) {
        $slug = [string]$c.slug
        try {
            $r = Remove-CustomItem -slug $slug
            if (-not $r.ok) { [void]$fails.Add('custom:' + $slug) }
        } catch { [void]$fails.Add('custom:' + $slug) }
    }

    # 3) the classic (full) menu switch
    try {
        $was = [bool](Get-ClassicMenu)
        if ($was -ne [bool]$base.classic) { [void](Set-ClassicMenu -on ([bool]$base.classic) -restart $false) }
        [void]$notes.Add('classic:' + [string]$base.classic)
    } catch { [void]$fails.Add('classic') }

    # 4) blocked shell extensions back to the baseline list
    $parent = 'Software\Microsoft\Windows\CurrentVersion\Shell Extensions\Blocked'
    $want = @{}
    foreach ($n in @($base.blocked)) { if ($n) { $want[[string]$n.ToUpperInvariant()] = $true } }
    try {
        $hkcu = [Microsoft.Win32.Registry]::CurrentUser
        $k = $hkcu.OpenSubKey($parent, $true)
        if ($null -ne $k) {
            foreach ($n in @($k.GetValueNames())) {
                if ($n -and -not $want.ContainsKey([string]$n.ToUpperInvariant())) {
                    try { $k.DeleteValue($n, $false) } catch { }
                }
            }
            $k.Close()
        }
        if ($want.Count -gt 0) {
            $k2 = $hkcu.CreateSubKey($parent)
            foreach ($n in @($base.blocked)) {
                if ($n) { $k2.SetValue([string]$n, '', [Microsoft.Win32.RegistryValueKind]::String) }
            }
            $k2.Close()
        }
        [void]$notes.Add('blocked:' + [string]$want.Count)
    } catch { [void]$fails.Add('blocked') }

    # 5) every verb back to how it was on the baseline
    $now = @{}
    foreach ($it in @(Get-FullScan -IncludeHandlers)) { $now[[string]$it.id] = $it }
    $basePaths = @{}
    $changed = 0
    foreach ($b in @($base.items)) {
        $bid = [string]$b.id
        $basePaths[[string]$b.path] = $true
        if ([string]$b.kind -ne 'verb') { continue }
        if (-not $now.ContainsKey($bid)) { continue }
        $cur = $now[$bid]
        if ([bool]$cur.hidden -eq [bool]$b.hidden) { continue }
        try {
            if ([bool]$b.hidden) { $r = Hide-Item -hk ([string]$b.hk) -sub ([string]$b.path) -kind 'verb' }
            else { $r = Show-Item -hk ([string]$b.hk) -sub ([string]$b.path) -kind 'verb' }
            if ($r.ok) { $changed++ } else { [void]$fails.Add([string]$b.path + ' :: ' + [string]$r.error) }
        } catch { [void]$fails.Add([string]$b.path) }
    }

    # 6) verbs hidden after the baseline that our log says we hid
    foreach ($ch in @($state.changes)) {
        $act = [string]$ch.action
        if ($act -ne 'hide-verb' -and $act -ne 'hide-verb-override') { continue }
        $p = [string]$ch.path
        if ($basePaths.ContainsKey($p)) { continue }
        $done = $false
        foreach ($it in $now.Values) {
            if ([string]$it.kind -eq 'verb' -and [string]$it.path -eq $p -and [bool]$it.hidden) {
                try {
                    $r = Show-Item -hk ([string]$it.hk) -sub ([string]$it.path) -kind 'verb'
                    if ($r.ok) { $changed++; $done = $true }
                } catch { }
                break
            }
        }
        if (-not $done -and $act -eq 'hide-verb-override') {
            # a per-user stub that holds nothing but our LegacyDisable flag
            try {
                $hkcu = [Microsoft.Win32.Registry]::CurrentUser
                $sk = $hkcu.OpenSubKey($p, $false)
                if ($null -ne $sk) {
                    $hasCmd = ($null -ne $sk.OpenSubKey('command', $false))
                    $vals = @($sk.GetValueNames())
                    $sk.Close()
                    if (-not $hasCmd -and ($vals -contains 'LegacyDisable') -and $vals.Count -le 2) {
                        $hkcu.DeleteSubKeyTree($p, $false)
                        $changed++
                    }
                }
            } catch { }
        }
    }

    # 7) change log and added-options list are empty again
    $state.changes = @()
    $state.custom = @()
    Save-State $state

    if ($restart) { try { Restart-Explorer } catch { } }

    return @{ ok = ($fails.Count -eq 0); restored = $changed; notes = @($notes); errors = @($fails) }
}
