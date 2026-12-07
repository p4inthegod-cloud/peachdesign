<#
.SYNOPSIS
  Automated multi-format progressive anti-shimmer thumbnail pipeline for PEACH Studio.
  Reads every *.jpg / *.png in assets/creatives/, detects exact dimensions & aspect ratio
  (16:9, 4:3, 1:1, 3:4, 9:16), generates 2-step HighQualityBicubic thumbnails (-sm, -md, -lg)
  so small ad typography never shimmers on 1x / 1.5x / 2x screens, and exports dimensions.json.
#>
param(
  [string]$Root = $PSScriptRoot,
  [int]$Quality = 94
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

if (-not $Root) { $Root = Get-Location }
$srcDir = Join-Path $Root 'assets\creatives'
$outDir = Join-Path $srcDir 'thumbs'

if (Test-Path $outDir) { Remove-Item -Recurse -Force $outDir }
New-Item -ItemType Directory -Force -Path $outDir | Out-Null

$jpgCodec = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq 'image/jpeg' }
$encParams = New-Object System.Drawing.Imaging.EncoderParameters(1)
$encParams.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter([System.Drawing.Imaging.Encoder]::Quality, [long]$Quality)

function Resize-Single([System.Drawing.Image]$img, [int]$w, [int]$h) {
  $bmp = New-Object System.Drawing.Bitmap($w, $h, [System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.CompositingMode = [System.Drawing.Drawing2D.CompositingMode]::SourceCopy
  $g.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
  $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
  $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
  $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
  $attrs = New-Object System.Drawing.Imaging.ImageAttributes
  $attrs.SetWrapMode([System.Drawing.Drawing2D.WrapMode]::TileFlipXY)
  $rect = New-Object System.Drawing.Rectangle(0, 0, $w, $h)
  $g.DrawImage($img, $rect, 0, 0, $img.Width, $img.Height, [System.Drawing.GraphicsUnit]::Pixel, $attrs)
  $attrs.Dispose()
  $g.Dispose()
  return $bmp
}

function Resize-Progressive([System.Drawing.Image]$orig, [int]$targetW, [int]$targetH) {
  $tw = [Math]::Max(1, [Math]::Min($targetW, $orig.Width))
  $th = [Math]::Max(1, [Math]::Min($targetH, $orig.Height))
  $cur = $orig
  $owned = $false
  while (($cur.Width -gt ($tw * 2.15)) -and ($cur.Height -gt ($th * 2.15))) {
    $nw = [int][Math]::Round($cur.Width / 2.0)
    $nh = [int][Math]::Round($cur.Height / 2.0)
    $next = Resize-Single $cur $nw $nh
    if ($owned) { $cur.Dispose() }
    $cur = $next
    $owned = $true
  }
  $final = Resize-Single $cur $tw $th
  if ($owned) { $cur.Dispose() }
  return $final
}

function Get-FormatInfo([int]$w, [int]$h) {
  $ar = $w / [double]$h
  if ($ar -ge 1.55) { return @{ fmt = '16:9'; orient = 'wide' } }
  if ($ar -ge 1.18) { return @{ fmt = '4:3';  orient = 'wide' } }
  if ($ar -ge 0.88) { return @{ fmt = '1:1';  orient = 'square' } }
  if ($ar -ge 0.65) { return @{ fmt = '3:4';  orient = 'portrait' } }
  return @{ fmt = '9:16'; orient = 'tall' }
}

$files = Get-ChildItem -Path $srcDir -File | Where-Object { $_.Extension -match '^\.(jpg|jpeg|png)$' } | Sort-Object Name
$meta = New-Object System.Collections.Generic.List[object]

foreach ($f in $files) {
  $slug = [System.IO.Path]::GetFileNameWithoutExtension($f.Name)
  $orig = [System.Drawing.Image]::FromFile($f.FullName)
  $w = $orig.Width
  $h = $orig.Height
  $ar = $w / [double]$h
  $info = Get-FormatInfo $w $h

  if ($info.orient -eq 'wide') {
    # Wide banners (16:9 / 4:3): Hero row height ~260px -> width ~466px; #works span-2 -> width ~700px
    $smH = [Math]::Min($h, 260); $smW = [int][Math]::Round($smH * $ar)
    $mdW = [Math]::Min($w, 700); $mdH = [int][Math]::Round($mdW / $ar)
    $lgW = [Math]::Min($w, 960); $lgH = [int][Math]::Round($lgW / $ar)
  } elseif ($info.orient -eq 'square') {
    # Square (1:1): Hero row height ~260px -> 260x260; #works 1-col -> 340x340
    $smW = [Math]::Min($w, 270); $smH = [int][Math]::Round($smW / $ar)
    $mdW = [Math]::Min($w, 380); $mdH = [int][Math]::Round($mdW / $ar)
    $lgW = [Math]::Min($w, 580); $lgH = [int][Math]::Round($lgW / $ar)
  } elseif ($info.orient -eq 'tall') {
    # Stories / Reels (9:16): Hero row height ~280px -> width ~158px; #works 1-col -> width ~340px
    $smH = [Math]::Min($h, 300); $smW = [int][Math]::Round($smH * $ar)
    $mdW = [Math]::Min($w, 340); $mdH = [int][Math]::Round($mdW / $ar)
    $lgW = [Math]::Min($w, 520); $lgH = [int][Math]::Round($lgW / $ar)
  } else {
    # Feed Portrait (3:4 / 4:5): Hero row height ~265px -> width ~200px; #works 1-col -> width ~340px
    $smW = [Math]::Min($w, 210); $smH = [int][Math]::Round($smW / $ar)
    $mdW = [Math]::Min($w, 340); $mdH = [int][Math]::Round($mdW / $ar)
    $lgW = [Math]::Min($w, 510); $lgH = [int][Math]::Round($lgW / $ar)
  }

  $bSm = Resize-Progressive $orig $smW $smH
  $bSm.Save((Join-Path $outDir "$slug-sm.jpg"), $jpgCodec, $encParams)
  $bSm.Dispose()

  $bMd = Resize-Progressive $orig $mdW $mdH
  $bMd.Save((Join-Path $outDir "$slug-md.jpg"), $jpgCodec, $encParams)
  $bMd.Dispose()

  $bLg = Resize-Progressive $orig $lgW $lgH
  $bLg.Save((Join-Path $outDir "$slug-lg.jpg"), $jpgCodec, $encParams)
  $bLg.Dispose()

  $orig.Dispose()

  $meta.Add([PSCustomObject]@{
    slug   = $slug
    file   = $f.Name
    w      = $w
    h      = $h
    fmt    = $info.fmt
    orient = $info.orient
    sm     = "${smW}x${smH}"
    md     = "${mdW}x${mdH}"
    lg     = "${lgW}x${lgH}"
  })
}

$jsonPath = Join-Path $srcDir 'dimensions.json'
$meta | ConvertTo-Json -Depth 3 | Set-Content -Path $jsonPath -Encoding UTF8

$thumbFiles = Get-ChildItem -Path $outDir -Filter '*.jpg'
$totalKB = [math]::Round((($thumbFiles | Measure-Object -Property Length -Sum).Sum / 1KB), 1)
Write-Output "Processed $($meta.Count) creatives -> $($thumbFiles.Count) progressive thumbnails ($totalKB KB total)"
$meta | Format-Table -AutoSize
