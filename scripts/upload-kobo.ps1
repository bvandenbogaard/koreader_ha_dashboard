<#
.SYNOPSIS
    Install the plugin on a Kobo connected over USB.

.DESCRIPTION
    Finds the Kobo's drive (volume label KOBOeReader), checks that KOReader is
    installed on it and mirrors this checkout's ha_dashboard.koplugin folder to
    .adds\koreader\plugins\ha_dashboard.koplugin. Files removed from the plugin
    are removed on the Kobo too; your settings (.adds\koreader\settings) are
    not touched.

    Connect the Kobo with a USB cable and tap "Connect" on its screen first.
    Restart KOReader on the Kobo afterwards to load the new version.

.PARAMETER Drive
    The Kobo's drive letter (e.g. E or E:) or a folder path. Found automatically
    when left out.

.PARAMETER Eject
    Safely eject the Kobo when the upload is done.

.EXAMPLE
    .\scripts\upload-kobo.ps1 -Eject

.EXAMPLE
    .\scripts\upload-kobo.ps1 -Drive F
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$Drive,
    [switch]$Eject
)

$ErrorActionPreference = 'Stop'

$PluginName = 'ha_dashboard.koplugin'
$Source = Join-Path (Split-Path $PSScriptRoot -Parent) $PluginName
$KoboLabel = 'KOBOeReader'

function Find-KoboRoot {
    if ($Drive) {
        # Accept "E", "E:", "E:\" or any folder path.
        if ($Drive -match '^[A-Za-z]:?\\?$') {
            return "$($Drive.Substring(0, 1).ToUpper()):\"
        }
        return $Drive
    }

    $volumes = @(Get-Volume | Where-Object { $_.FileSystemLabel -eq $KoboLabel -and $_.DriveLetter })
    if ($volumes.Count -eq 0) {
        throw "No Kobo found. Connect it over USB, tap 'Connect' on its screen, or pass -Drive."
    }
    if ($volumes.Count -gt 1) {
        $letters = ($volumes | ForEach-Object { "$($_.DriveLetter):" }) -join ', '
        throw "More than one Kobo found ($letters); pick one with -Drive."
    }
    return "$($volumes[0].DriveLetter):\"
}

if (-not (Test-Path (Join-Path $Source '_meta.lua'))) {
    throw "Plugin not found at $Source."
}

$root = Find-KoboRoot
$koreader = Join-Path $root '.adds\koreader'
if (-not (Test-Path (Join-Path $root '.kobo'))) {
    throw "$root doesn't look like a Kobo (no .kobo folder)."
}
if (-not (Test-Path $koreader)) {
    throw "KOReader isn't installed on the Kobo at $root (no .adds\koreader folder)."
}

$target = Join-Path $koreader "plugins\$PluginName"
$version = (Select-String -Path (Join-Path $Source '_meta.lua') -Pattern 'version\s*=\s*"([^"]+)"').Matches.Groups[1].Value
Write-Host "Uploading $PluginName $version to $target"

if ($PSCmdlet.ShouldProcess($target, "Mirror $Source")) {
    # /MIR mirrors the folder, deleting files that no longer exist in the source.
    # /FFT allows for the FAT file system's 2-second timestamps, so unchanged files are skipped.
    robocopy $Source $target /MIR /FFT /R:2 /W:2 /NJH /NJS /NP /NDL /XF '*.out' 'Thumbs.db' '.DS_Store' | Out-Host
    # robocopy exit codes 0-7 mean success (with or without changes), 8 and up mean failure.
    if ($LASTEXITCODE -ge 8) {
        throw "Copying failed (robocopy exit code $LASTEXITCODE)."
    }
    $global:LASTEXITCODE = 0
    Write-Host "Done. Restart KOReader on the Kobo to load the new version."
}

# Ejecting the way Windows documents it for removable media: lock the volume
# (only possible once no program has a file open on it), dismount it (writes out
# everything still in the write cache), then eject the media. Unlike Explorer's
# Eject, a busy drive doesn't pop up a dialog, so the lock can simply be retried.
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class KoboVolume {
    const uint GENERIC_READ = 0x80000000, GENERIC_WRITE = 0x40000000;
    const uint FILE_SHARE_READ = 1, FILE_SHARE_WRITE = 2, OPEN_EXISTING = 3;
    const uint FSCTL_LOCK_VOLUME = 0x00090018, FSCTL_DISMOUNT_VOLUME = 0x00090020;
    const uint IOCTL_STORAGE_MEDIA_REMOVAL = 0x002D4804, IOCTL_STORAGE_EJECT_MEDIA = 0x002D4808;

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern IntPtr CreateFileW(string name, uint access, uint share, IntPtr security,
        uint disposition, uint flags, IntPtr template);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool DeviceIoControl(IntPtr device, uint code, byte[] input, uint inputSize,
        IntPtr output, uint outputSize, out uint returned, IntPtr overlapped);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool FlushFileBuffers(IntPtr handle);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool CloseHandle(IntPtr handle);

    static bool Control(IntPtr volume, uint code, byte[] input) {
        uint returned;
        return DeviceIoControl(volume, code, input, input == null ? 0u : (uint)input.Length,
            IntPtr.Zero, 0, out returned, IntPtr.Zero);
    }

    // Returns "ok", or the step that failed and its Windows error code, e.g. "lock:32".
    public static string Eject(string letter, int attempts, int delayMs) {
        IntPtr volume = CreateFileW(@"\\.\" + letter + ":", GENERIC_READ | GENERIC_WRITE,
            FILE_SHARE_READ | FILE_SHARE_WRITE, IntPtr.Zero, OPEN_EXISTING, 0, IntPtr.Zero);
        if (volume == new IntPtr(-1)) return "open:" + Marshal.GetLastWin32Error();
        try {
            FlushFileBuffers(volume);
            bool locked = false;
            int error = 0;
            for (int i = 0; i < attempts && !locked; i++) {
                locked = Control(volume, FSCTL_LOCK_VOLUME, null);
                if (!locked) {
                    error = Marshal.GetLastWin32Error();
                    System.Threading.Thread.Sleep(delayMs);
                }
            }
            if (!locked) return "lock:" + error;
            if (!Control(volume, FSCTL_DISMOUNT_VOLUME, null)) return "dismount:" + Marshal.GetLastWin32Error();
            Control(volume, IOCTL_STORAGE_MEDIA_REMOVAL, new byte[] { 0 }); // allow removal
            if (!Control(volume, IOCTL_STORAGE_EJECT_MEDIA, null)) return "eject:" + Marshal.GetLastWin32Error();
            return "ok";
        } finally {
            CloseHandle(volume); // also releases the lock
        }
    }
}
'@

# Fallback when Windows doesn't let us open the volume: Explorer's own Eject.
function Invoke-ExplorerEject([string]$driveName) {
    $item = (New-Object -ComObject Shell.Application).Namespace(17).ParseName($driveName)
    if (-not $item) {
        throw "Can't find $driveName to eject it."
    }
    $verb = $item.Verbs() | Where-Object { ($_.Name -replace '&', '') -eq 'Eject' } | Select-Object -First 1
    if ($verb) {
        $verb.DoIt()
    } else {
        $item.InvokeVerb('Eject')
    }
}

# Wait for the drive to disappear (the Kobo leaving its USB screen).
function Wait-DriveGone([string]$driveName, [int]$seconds) {
    $deadline = (Get-Date).AddSeconds($seconds)
    while ((Test-Path "$driveName\") -and (Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 500
    }
    return -not (Test-Path "$driveName\")
}

if ($Eject -and $root -match '^[A-Z]:\\$' -and $PSCmdlet.ShouldProcess($root, 'Eject')) {
    $driveName = $root.TrimEnd('\')
    # Don't hold the drive ourselves.
    if ((Get-Location).Path -like "$driveName*") { Set-Location $PSScriptRoot }

    Write-Host "Waiting for all writes to $driveName to finish, then ejecting..."
    $result = [KoboVolume]::Eject($driveName.Substring(0, 1), 30, 500)
    $step, $code = $result -split ':'

    if ($result -eq 'ok') {
        [void](Wait-DriveGone $driveName 15)
        Write-Host "Ejected $driveName; all data is written. You can unplug the Kobo once it leaves the USB screen."
    } elseif ($step -eq 'open') {
        # Not allowed to open the volume (error $code): let Explorer do it.
        Write-Verbose "Can't open $driveName directly (error $code); using Explorer's Eject."
        Invoke-ExplorerEject $driveName
        if (Wait-DriveGone $driveName 15) {
            Write-Host "Ejected $driveName; you can unplug the Kobo once it leaves the USB screen."
        } else {
            Write-Warning "Couldn't eject $driveName. Eject it from Explorer before unplugging."
            exit 1
        }
    } elseif ($step -eq 'lock') {
        Write-Warning ("Not ejected: a program still had a file open on $driveName after 15 seconds " +
            "(an Explorer window, a file viewer or a virus scan?). Close it and run with -Eject again.")
        exit 1
    } else {
        Write-Warning "Couldn't eject $driveName ($step failed with Windows error $code). Eject it from Explorer before unplugging."
        exit 1
    }
}
