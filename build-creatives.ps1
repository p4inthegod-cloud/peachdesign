<#
.SYNOPSIS
  Studio-grade multi-format Lanczos-3 + Luminance Unsharp Mask thumbnail pipeline for PEACH Studio.
  Reads every *.jpg / *.png in assets/creatives/ (without modifying originals), detects exact dimensions
  and aspect ratio (16:9, 4:3, 1:1, 3:4, 9:16), generates supersampled Lanczos-3 Q98 thumbnails
  (-sm for 1x, -md for 1.5x/2x Retina, -hd optical-clarity master for 3x & Lightbox), and writes dimensions.json.
#>
param(
  [string]$Root = $PSScriptRoot,
  [int]$Quality = 97
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @"
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

public static class PeachLanczos {
  private static double Lanczos(double x, int a) {
    if (x == 0.0) return 1.0;
    double ax = Math.Abs(x);
    if (ax >= a) return 0.0;
    double pix = Math.PI * x;
    return (a * Math.Sin(pix) * Math.Sin(pix / a)) / (pix * pix);
  }

  public static Bitmap Process(Bitmap src, int dstW, int dstH, double sharpAmount, double threshold) {
    int sw = src.Width, sh = src.Height;
    Bitmap sBmp = src.PixelFormat == PixelFormat.Format24bppRgb
      ? src
      : src.Clone(new Rectangle(0, 0, sw, sh), PixelFormat.Format24bppRgb);
    BitmapData sData = sBmp.LockBits(new Rectangle(0, 0, sw, sh), ImageLockMode.ReadOnly, PixelFormat.Format24bppRgb);
    int sStride = sData.Stride;
    byte[] sBuf = new byte[sStride * sh];
    Marshal.Copy(sData.Scan0, sBuf, 0, sBuf.Length);
    sBmp.UnlockBits(sData);
    if (sBmp != src) sBmp.Dispose();

    double[] dst;
    if (sw == dstW && sh == dstH) {
      dst = new double[dstH * dstW * 3];
      for (int y = 0; y < sh; y++) {
        int rOff = y * sStride;
        int dRow = y * dstW * 3;
        for (int x = 0; x < sw; x++) {
          int so = rOff + x * 3;
          int doff = dRow + x * 3;
          dst[doff] = sBuf[so]; dst[doff + 1] = sBuf[so + 1]; dst[doff + 2] = sBuf[so + 2];
        }
      }
    } else {
      double[] tmp = new double[sh * dstW * 3];
      double scaleX = (double)sw / dstW;
      double fScaleX = Math.Max(1.0, scaleX);
      int a = 3;
      double radX = a * fScaleX;

      for (int dx = 0; dx < dstW; dx++) {
        double center = (dx + 0.5) * scaleX - 0.5;
        int left = Math.Max(0, (int)Math.Floor(center - radX));
        int right = Math.Min(sw - 1, (int)Math.Ceiling(center + radX));
        int count = right - left + 1;
        double[] w = new double[count];
        double wsum = 0;
        for (int i = 0; i < count; i++) {
          double val = Lanczos((left + i - center) / fScaleX, a);
          w[i] = val; wsum += val;
        }
        for (int i = 0; i < count; i++) w[i] /= wsum;

        for (int y = 0; y < sh; y++) {
          double b = 0, g = 0, r = 0;
          int rowOff = y * sStride;
          for (int i = 0; i < count; i++) {
            int off = rowOff + (left + i) * 3;
            double wi = w[i];
            b += sBuf[off] * wi;
            g += sBuf[off + 1] * wi;
            r += sBuf[off + 2] * wi;
          }
          int tOff = (y * dstW + dx) * 3;
          tmp[tOff] = b; tmp[tOff + 1] = g; tmp[tOff + 2] = r;
        }
      }

      dst = new double[dstH * dstW * 3];
      double scaleY = (double)sh / dstH;
      double fScaleY = Math.Max(1.0, scaleY);
      double radY = a * fScaleY;

      for (int dy = 0; dy < dstH; dy++) {
        double center = (dy + 0.5) * scaleY - 0.5;
        int top = Math.Max(0, (int)Math.Floor(center - radY));
        int bottom = Math.Min(sh - 1, (int)Math.Ceiling(center + radY));
        int count = bottom - top + 1;
        double[] w = new double[count];
        double wsum = 0;
        for (int i = 0; i < count; i++) {
          double val = Lanczos((top + i - center) / fScaleY, a);
          w[i] = val; wsum += val;
        }
        for (int i = 0; i < count; i++) w[i] /= wsum;

        for (int dx = 0; dx < dstW; dx++) {
          double b = 0, g = 0, r = 0;
          for (int i = 0; i < count; i++) {
            int off = ((top + i) * dstW + dx) * 3;
            double wi = w[i];
            b += tmp[off] * wi;
            g += tmp[off + 1] * wi;
            r += tmp[off + 2] * wi;
          }
          int dOff = (dy * dstW + dx) * 3;
          dst[dOff] = b; dst[dOff + 1] = g; dst[dOff + 2] = r;
        }
      }
    }

    // Delicate luminance-only Unsharp Mask (3x3 Gaussian): crisp edges & text, zero color halos
    Bitmap outBmp = new Bitmap(dstW, dstH, PixelFormat.Format24bppRgb);
    BitmapData dData = outBmp.LockBits(new Rectangle(0, 0, dstW, dstH), ImageLockMode.WriteOnly, PixelFormat.Format24bppRgb);
    int dStride = dData.Stride;
    byte[] dBuf = new byte[dStride * dstH];
    double[] kw = { 1, 2, 1, 2, 4, 2, 1, 2, 1 };

    for (int y = 0; y < dstH; y++) {
      int ym = Math.Max(0, y - 1), yp = Math.Min(dstH - 1, y + 1);
      int[] ys = { ym, y, yp };
      for (int x = 0; x < dstW; x++) {
        int xm = Math.Max(0, x - 1), xp = Math.Min(dstW - 1, x + 1);
        int cOff = (y * dstW + x) * 3;
        double cb = dst[cOff], cg = dst[cOff + 1], cr = dst[cOff + 2];
        double delta = 0;

        if (sharpAmount > 0.0) {
          double lumC = 0.114 * cb + 0.587 * cg + 0.299 * cr;
          int[] xs = { xm, x, xp };
          double sumL = 0;
          int ki = 0;
          for (int iy = 0; iy < 3; iy++) {
            int yOff = ys[iy] * dstW;
            for (int ix = 0; ix < 3; ix++) {
              int nOff = (yOff + xs[ix]) * 3;
              sumL += (0.114 * dst[nOff] + 0.587 * dst[nOff + 1] + 0.299 * dst[nOff + 2]) * kw[ki++];
            }
          }
          double diff = lumC - (sumL / 16.0);
          if (Math.Abs(diff) > threshold) {
            delta = diff * sharpAmount;
            if (delta > 26.0) delta = 26.0;
            if (delta < -26.0) delta = -26.0;
          }
        }
        int oOff = y * dStride + x * 3;
        dBuf[oOff]     = (byte)Math.Max(0, Math.Min(255, Math.Round(cb + delta)));
        dBuf[oOff + 1] = (byte)Math.Max(0, Math.Min(255, Math.Round(cg + delta)));
        dBuf[oOff + 2] = (byte)Math.Max(0, Math.Min(255, Math.Round(cr + delta)));
      }
    }
    Marshal.Copy(dBuf, 0, dData.Scan0, dBuf.Length);
    outBmp.UnlockBits(dData);
    return outBmp;
  }
}
"@

if (-not $Root) { $Root = Get-Location }
$srcDir = Join-Path $Root 'assets\creatives'
$outDir = Join-Path $srcDir 'thumbs'

if (Test-Path $outDir) { Remove-Item -Recurse -Force $outDir }
New-Item -ItemType Directory -Force -Path $outDir | Out-Null

$jpgCodec = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq 'image/jpeg' }
$epHi = New-Object System.Drawing.Imaging.EncoderParameters(1)
$epHi.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter([System.Drawing.Imaging.Encoder]::Quality, [long]$Quality)
$epSm = New-Object System.Drawing.Imaging.EncoderParameters(1)
$epSm.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter([System.Drawing.Imaging.Encoder]::Quality, [long]98)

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
  $orig = [System.Drawing.Bitmap]::FromFile($f.FullName)
  $w = $orig.Width
  $h = $orig.Height
  $ar = $w / [double]$h
  $info = Get-FormatInfo $w $h

  # Supersampled (~1.3x-1.5x of desktop 1x rendered size, strictly < 2.0x to avoid bilinear shimmer)
  if ($info.orient -eq 'wide') {
    $smW = [Math]::Min($w, 680); $smH = [int][Math]::Round($smW / $ar)
    $mdW = $w; $mdH = $h
  } elseif ($info.orient -eq 'square') {
    $smW = [Math]::Min($w, 440); $smH = [int][Math]::Round($smW / $ar)
    $mdW = [Math]::Min($w, 720); $mdH = [int][Math]::Round($mdW / $ar)
  } elseif ($info.orient -eq 'tall') {
    $smW = [Math]::Min($w, 280); $smH = [int][Math]::Round($smW / $ar)
    $mdW = [Math]::Min($w, 480); $mdH = [int][Math]::Round($mdW / $ar)
  } else {
    $smW = [Math]::Min($w, 340); $smH = [int][Math]::Round($smW / $ar)
    $mdW = [Math]::Min($w, 560); $mdH = [int][Math]::Round($mdW / $ar)
  }

  $bSm = [PeachLanczos]::Process($orig, $smW, $smH, 0.24, 3.5)
  $bSm.Save((Join-Path $outDir "$slug-sm.jpg"), $jpgCodec, $epSm)
  $bSm.Dispose()

  $bMd = [PeachLanczos]::Process($orig, $mdW, $mdH, 0.22, 3.5)
  $bMd.Save((Join-Path $outDir "$slug-md.jpg"), $jpgCodec, $epHi)
  $bMd.Dispose()

  # Full native optical-clarity master for 3x Retina & Lightbox Modal (raw file untouched)
  $bHd = [PeachLanczos]::Process($orig, $w, $h, 0.22, 4.0)
  $bHd.Save((Join-Path $outDir "$slug-hd.jpg"), $jpgCodec, $epHi)
  $bHd.Dispose()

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
    hd     = "${w}x${h}"
  })
}

$jsonPath = Join-Path $srcDir 'dimensions.json'
$meta | ConvertTo-Json -Depth 3 | Set-Content -Path $jsonPath -Encoding UTF8

$thumbFiles = Get-ChildItem -Path $outDir -Filter '*.jpg'
$totalMB = [math]::Round((($thumbFiles | Measure-Object -Property Length -Sum).Sum / 1MB), 2)
Write-Output "Processed $($meta.Count) creatives -> $($thumbFiles.Count) Lanczos-3 sharpened assets ($totalMB MB total)"
