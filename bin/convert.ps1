# MyT Studio - Context Menu Studio : bin\convert.ps1
# Converter behind the "Convert to" context submenu.
# Usage: powershell -File convert.ps1 -Target png -Path "C:\file.jpg"
# English-only (PS 5.1 reads .ps1 without BOM as ANSI).
param([string]$Target = '', [string]$Path = '', [switch]$Quiet)

Set-StrictMode -Off
$ErrorActionPreference = 'Stop'
$script:Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$script:StateDir = Join-Path $script:Root 'state'
$script:Inv = [System.Globalization.CultureInfo]::InvariantCulture

function Write-Log([string]$msg) {
    try {
        if (-not (Test-Path -LiteralPath $script:StateDir)) { [void](New-Item -ItemType Directory -Path $script:StateDir -Force) }
        $line = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + ' | ' + $msg + [Environment]::NewLine
        [System.IO.File]::AppendAllText((Join-Path $script:StateDir 'convert.log'), $line, [System.Text.Encoding]::UTF8)
    } catch { }
}

function Fail([string]$msg) {
    Write-Log ('ERROR ' + $msg)
    if (-not $Quiet) {
        try {
            Add-Type -AssemblyName System.Windows.Forms
            [void][System.Windows.Forms.MessageBox]::Show($msg, 'MyT Studio', 'OK', 'Error')
        } catch { }
    }
    exit 1
}

function Get-OutPath([string]$src, [string]$ext) {
    $dir = [System.IO.Path]::GetDirectoryName($src)
    $base = [System.IO.Path]::GetFileNameWithoutExtension($src)
    $out = Join-Path $dir ($base + '.' + $ext)
    $i = 2
    while (Test-Path -LiteralPath $out) {
        $out = Join-Path $dir ($base + ' (' + $i + ').' + $ext)
        $i++
    }
    return $out
}

# ---------------- ffmpeg ----------------
function Find-FFmpeg {
    $c = Get-Command 'ffmpeg.exe' -ErrorAction SilentlyContinue
    if ($null -ne $c -and $c.Source) { return $c.Source }
    $link = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links\ffmpeg.exe'
    if (Test-Path -LiteralPath $link) { return $link }
    $pkg = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'
    if (Test-Path -LiteralPath $pkg) {
        $f = Get-ChildItem -LiteralPath $pkg -Recurse -Filter 'ffmpeg.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($null -ne $f) { return $f.FullName }
    }
    return ''
}

function Invoke-FF([string[]]$ffArgs) {
    $ff = Find-FFmpeg
    if (-not $ff) { throw 'This conversion needs ffmpeg, which is not installed.' }
    $p = Start-Process -FilePath $ff -ArgumentList $ffArgs -WindowStyle Hidden -Wait -PassThru
    if ($p.ExitCode -ne 0) { throw ('ffmpeg failed (exit ' + $p.ExitCode + ').') }
}

# ---------------- WebP still frame (ffmpeg, then Windows WIC) ----------------
function Get-WebpStill([string]$src) {
    $tmp = [System.IO.Path]::GetTempFileName() + '.png'
    $q = '"'
    $ok = $false
    try {
        Invoke-FF @('-hide_banner', '-loglevel', 'error', '-y', '-i', ($q + $src + $q), '-frames:v', '1', ($q + $tmp + $q))
        if (Test-Path -LiteralPath $tmp) { $ok = $true }
    } catch { $ok = $false }
    if ($ok) { return $tmp }
    try {
        Add-Type -AssemblyName PresentationCore, WindowsBase
        $fs = [System.IO.File]::OpenRead($src)
        try {
            $dec = [Windows.Media.Imaging.BitmapDecoder]::Create($fs, [Windows.Media.Imaging.BitmapCreateOptions]::None, [Windows.Media.Imaging.BitmapCacheOption]::OnLoad)
            $cb = New-Object Windows.Media.Imaging.CachedBitmap($dec.Frames[0], [Windows.Media.Imaging.BitmapCreateOptions]::None, [Windows.Media.Imaging.BitmapCacheOption]::OnLoad)
            $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
            $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($cb))
            $o = [System.IO.File]::Create($tmp)
            try { $enc.Save($o) } finally { $o.Close() }
        } finally { $fs.Close() }
        if ((Test-Path -LiteralPath $tmp) -and ((Get-Item -LiteralPath $tmp).Length -gt 0)) { return $tmp }
    } catch { }
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
    throw 'This WebP file could not be read (it may be damaged).'
}

# ---------------- images (.NET GDI+) ----------------
function Save-Jpeg([System.Drawing.Image]$img, [string]$out, [int]$quality) {
    $w = $img.Width; $h = $img.Height
    $bmp = New-Object System.Drawing.Bitmap($w, $h, [System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
    try {
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        try {
            $g.Clear([System.Drawing.Color]::White)
            $g.DrawImage($img, 0, 0, $w, $h)
        } finally { $g.Dispose() }
        $codec = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq 'image/jpeg' } | Select-Object -First 1
        $ep = New-Object System.Drawing.Imaging.EncoderParameters(1)
        $ep.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter([System.Drawing.Imaging.Encoder]::Quality, [int64]$quality)
        $bmp.Save($out, $codec, $ep)
        $ep.Dispose()
    } finally { $bmp.Dispose() }
}

function Convert-Image([string]$src, [string]$target, [string]$out) {
    Add-Type -AssemblyName System.Drawing
    $img = $null
    try {
        $img = [System.Drawing.Image]::FromFile($src)
        switch ($target) {
            'jpg'  { Save-Jpeg $img $out 92 }
            'png'  { $img.Save($out, [System.Drawing.Imaging.ImageFormat]::Png) }
            'bmp'  { $img.Save($out, [System.Drawing.Imaging.ImageFormat]::Bmp) }
            'gif'  { $img.Save($out, [System.Drawing.Imaging.ImageFormat]::Gif) }
            'tif'  { $img.Save($out, [System.Drawing.Imaging.ImageFormat]::Tiff) }
            default { throw ('Unsupported image target: ' + $target) }
        }
    } finally { if ($null -ne $img) { $img.Dispose() } }
}

function Convert-ImageToPdf([string]$src, [string]$dst) {
    Add-Type -AssemblyName System.Drawing
    $pw = 0; $ph = 0; $jb = $null
    $img = $null
    try {
        $img = [System.Drawing.Image]::FromFile($src)
        $pw = $img.Width; $ph = $img.Height
        $ext = [System.IO.Path]::GetExtension($src).ToLower()
        if ($ext -eq '.jpg' -or $ext -eq '.jpeg') {
            $jb = [System.IO.File]::ReadAllBytes($src)
        } else {
            $ms = New-Object System.IO.MemoryStream
            $w = [int]$pw; $h = [int]$ph
            $bmp = New-Object System.Drawing.Bitmap($w, $h, [System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
            $g = [System.Drawing.Graphics]::FromImage($bmp)
            $g.Clear([System.Drawing.Color]::White)
            $g.DrawImage($img, 0, 0, $w, $h)
            $g.Dispose()
            $codec = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq 'image/jpeg' } | Select-Object -First 1
            $ep = New-Object System.Drawing.Imaging.EncoderParameters(1)
            $ep.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter([System.Drawing.Imaging.Encoder]::Quality, [int64]90)
            $bmp.Save($ms, $codec, $ep)
            $ep.Dispose(); $bmp.Dispose()
            $jb = $ms.ToArray(); $ms.Dispose()
        }
    } finally { if ($null -ne $img) { $img.Dispose() } }

    $W = ([double]$pw * 72.0 / 96.0).ToString('0.##', $script:Inv)
    $H = ([double]$ph * 72.0 / 96.0).ToString('0.##', $script:Inv)
    $content = 'q ' + $W + ' 0 0 ' + $H + ' 0 0 cm /Im0 Do Q'
    $cb = [System.Text.Encoding]::ASCII.GetBytes($content)

    $fs = New-Object System.IO.MemoryStream
    $ascii = [System.Text.Encoding]::ASCII
    $offs = @{}
    function WAscii($s) { $b = $ascii.GetBytes($s); $fs.Write($b, 0, $b.Length) }

    WAscii "%PDF-1.4`n"
    $offs[1] = $fs.Position
    WAscii "1 0 obj`n<< /Type /Catalog /Pages 2 0 R >>`nendobj`n"
    $offs[2] = $fs.Position
    WAscii "2 0 obj`n<< /Type /Pages /Kids [3 0 R] /Count 1 >>`nendobj`n"
    $offs[3] = $fs.Position
    WAscii ("3 0 obj`n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 " + $W + " " + $H + "] /Resources << /XObject << /Im0 4 0 R >> >> /Contents 5 0 R >>`nendobj`n")
    $offs[4] = $fs.Position
    WAscii ("4 0 obj`n<< /Type /XObject /Subtype /Image /Width " + [int]$pw + " /Height " + [int]$ph + " /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length " + $jb.Length + " >>`nstream`n")
    $fs.Write($jb, 0, $jb.Length)
    WAscii "`nendstream`nendobj`n"
    $offs[5] = $fs.Position
    WAscii ("5 0 obj`n<< /Length " + $cb.Length + " >>`nstream`n")
    $fs.Write($cb, 0, $cb.Length)
    WAscii "`nendstream`nendobj`n"
    $xref = $fs.Position
    WAscii "xref`n0 6`n"
    WAscii "0000000000 65535 f `n"
    foreach ($i in 1..5) {
        $o = ([int64]$offs[$i]).ToString('0000000000', $script:Inv)
        WAscii ($o + " 00000 n `n")
    }
    WAscii ("trailer`n<< /Size 6 /Root 1 0 R >>`nstartxref`n" + $xref + "`n%%EOF`n")
    [System.IO.File]::WriteAllBytes($dst, $fs.ToArray())
    $fs.Dispose()
}

# ---------------- office (COM) ----------------
function Release-App($app) {
    if ($null -ne $app) {
        try { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($app) } catch { }
    }
    [GC]::Collect(); [GC]::WaitForPendingFinalizers()
}

function Convert-Word([string]$src, [string]$target, [string]$out) {
    $app = $null
    try {
        $app = New-Object -ComObject Word.Application
        $app.Visible = $false
        $app.DisplayAlerts = 0
        if ($target -eq 'pdf') {
            $doc = $app.Documents.Open($src, $false, $true)
            try { $doc.ExportAsFixedFormat($out, 17) } finally { $doc.Close(0) }
        } else {
            throw ('Unsupported Word target: ' + $target)
        }
    } finally {
        if ($null -ne $app) { try { $app.Quit() } catch { } }
        Release-App $app
    }
}

function Convert-PowerPoint([string]$src, [string]$target, [string]$out) {
    $app = $null
    try {
        $app = New-Object -ComObject PowerPoint.Application
        if ($target -ne 'pdf') { throw ('Unsupported PowerPoint target: ' + $target) }
        $pres = $app.Presentations.Open($src, $true, $false, $false)
        try { $pres.SaveAs($out, 32) } finally { $pres.Close() }
    } finally {
        if ($null -ne $app) { try { $app.Quit() } catch { } }
        Release-App $app
    }
}

function Convert-Excel([string]$src, [string]$target, [string]$out) {
    $app = $null
    try {
        $app = New-Object -ComObject Excel.Application
        $app.Visible = $false
        $app.DisplayAlerts = $false
        $wb = $app.Workbooks.Open($src, 0, $true)
        try {
            if ($target -eq 'pdf') { $wb.ExportAsFixedFormat(0, $out) }
            elseif ($target -eq 'csv') { $wb.SaveAs($out, 6) }
            else { throw ('Unsupported Excel target: ' + $target) }
        } finally { $wb.Close($false) }
    } finally {
        if ($null -ne $app) { try { $app.Quit() } catch { } }
        Release-App $app
    }
}

# ---------------- media (ffmpeg) ----------------
function Convert-Media([string]$src, [string]$target, [string]$out) {
    $q = '"'
    $in = $q + $src + $q
    $dst = $q + $out + $q
    switch ($target) {
        'mp3' { Invoke-FF @('-hide_banner', '-loglevel', 'error', '-y', '-i', $in, '-vn', '-c:a', 'libmp3lame', '-q:a', '2', $dst) }
        'wav' { Invoke-FF @('-hide_banner', '-loglevel', 'error', '-y', '-i', $in, '-vn', '-c:a', 'pcm_s16le', $dst) }
        'gif' { Invoke-FF @('-hide_banner', '-loglevel', 'error', '-y', '-i', $in, '-vf', 'fps=12,scale=480:-2:flags=lanczos', '-loop', '0', $dst) }
        default { throw ('Unsupported media target: ' + $target) }
    }
}

# ---------------- main ----------------
try {
    if (-not $Target -or -not $Path) { Fail 'Missing arguments (-Target, -Path).' }
    $src = $Path
    if (-not (Test-Path -LiteralPath $src)) { Fail ('File not found: ' + $src) }
    $ext = [System.IO.Path]::GetExtension($src).ToLower()
    $t = $Target.ToLower()
    if ($t -eq 'jpeg') { $t = 'jpg' }
    if ($t -eq 'tiff') { $t = 'tif' }

    $imgExts = @('.jpg', '.jpeg', '.png', '.bmp', '.gif', '.tif', '.tiff', '.webp')
    $wordExts = @('.doc', '.docx', '.rtf', '.txt')
    $pptExts = @('.ppt', '.pptx')
    $xlsExts = @('.xls', '.xlsx')
    $vidExts = @('.mp4', '.mov', '.mkv', '.avi', '.webm', '.m4v')

    $outExt = $t
    $out = Get-OutPath $src $outExt

    if ($t -eq 'pdf') {
        if ($imgExts -contains $ext) {
            if ($ext -eq '.webp') {
                $tmp = Get-WebpStill $src
                try {
                    Convert-ImageToPdf $tmp $out
                } finally { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue } }
            } else { Convert-ImageToPdf $src $out }
        }
        elseif ($wordExts -contains $ext) { Convert-Word $src 'pdf' $out }
        elseif ($pptExts -contains $ext) { Convert-PowerPoint $src 'pdf' $out }
        elseif ($xlsExts -contains $ext) { Convert-Excel $src 'pdf' $out }
        else { throw ('No PDF converter for ' + $ext) }
    }
    elseif ($imgExts -contains $ext) {
        if ($ext -eq '.webp') {
            $q = '"'
            $still = Get-WebpStill $src
            try {
                if ($t -eq 'webp') {
                    Invoke-FF @('-hide_banner', '-loglevel', 'error', '-y', '-i', ($q + $still + $q), '-frames:v', '1', '-c:v', 'libwebp', '-q:v', '85', ($q + $out + $q))
                } else { Convert-Image $still $t $out }
            } finally { if (Test-Path -LiteralPath $still) { Remove-Item -LiteralPath $still -Force -ErrorAction SilentlyContinue } }
        }
        elseif ($t -eq 'webp') {
            $q = '"'
            Invoke-FF @('-hide_banner', '-loglevel', 'error', '-y', '-i', ($q + $src + $q), '-frames:v', '1', '-c:v', 'libwebp', '-q:v', '85', ($q + $out + $q))
        }
        else { Convert-Image $src $t $out }
    }
    elseif ($t -eq 'csv' -or ($t -eq 'pdf' -and $xlsExts -contains $ext)) {
        Convert-Excel $src $t $out
    }
    elseif ($vidExts -contains $ext -or @('.mp3', '.wav', '.m4a', '.aac', '.flac', '.ogg') -contains $ext) {
        Convert-Media $src $t $out
    }
    else { throw ('Conversion not supported: ' + $ext + ' -> ' + $t) }

    if (-not (Test-Path -LiteralPath $out)) { throw 'Converter produced no file.' }
    $len = (Get-Item -LiteralPath $out).Length
    Write-Log ('OK ' + $ext + ' -> ' + $t + ' | ' + $len + ' bytes | ' + $src)
    exit 0
} catch {
    Fail ($_.Exception.Message)
}
