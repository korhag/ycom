# Set up the pinned Godot editor and Switchyard's desktop export templates.
# Run with Windows PowerShell 5.1 or PowerShell 7.
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

if ([Environment]::OSVersion.Platform -ne 'Win32NT') {
    throw 'This installer runs on Windows. On Linux or macOS use scripts/install.sh.'
}

$version = '4.5.1'
$templateVersion = "$version.stable"
$archivePrefix = "Godot_v$version-stable"
$releaseUrl = "https://github.com/godotengine/godot-builds/releases/download/$version-stable"
$localArchives = $env:SWITCHYARD_GODOT_ARCHIVES
if ($localArchives) {
    $localArchives = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($localArchives)
}
$repo = Split-Path -Parent $PSScriptRoot
$toolchain = Join-Path $repo '.toolchain'
$hashList = Join-Path $PSScriptRoot "godot-$version.sha256"
$templateFiles = @(
    'version.txt'
    'linux_release.x86_64'
    'windows_release_x86_64.exe'
    'windows_release_x86_64_console.exe'
    'macos.zip'
)

try {
    $architecture = [string][System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture
} catch {
    $architecture = $env:PROCESSOR_ARCHITEW6432
    if (-not $architecture) {
        $architecture = $env:PROCESSOR_ARCHITECTURE
    }
}
switch -Regex ($architecture) {
    '^(X64|AMD64)$' { $hostArch = 'x86_64'; $archiveArch = 'win64'; break }
    '^Arm64$' { $hostArch = 'arm64'; $archiveArch = 'windows_arm64'; break }
    default { throw "Unsupported Windows architecture '$architecture'. Switchyard's setup supports x64 and Arm64." }
}

$installation = Join-Path $toolchain "godot-$version/windows-$hostArch"
$console = Join-Path $installation 'godot_console.exe'
$templateDir = Join-Path $installation "editor_data/export_templates/$templateVersion"

function Get-VerifiedArchive([string] $Name, [string] $StagingDirectory) {
    $match = @(
        foreach ($line in Get-Content -LiteralPath $hashList) {
            if ($line -match '^([a-fA-F0-9]{64})\s+(.+)$' -and $Matches[2] -ceq $Name) {
                $Matches[1]
            }
        }
    )
    if ($match.Count -ne 1) {
        throw "Expected exactly one SHA-256 checksum for $Name in $hashList."
    }
    if ($localArchives) {
        $archivePath = Join-Path $localArchives $Name
        if (-not [IO.File]::Exists($archivePath)) {
            throw "SWITCHYARD_GODOT_ARCHIVES is set, but '$archivePath' does not exist."
        }
    } else {
        $archivePath = Join-Path $StagingDirectory $Name
        Write-Host "Downloading $Name..."
        Invoke-WebRequest -Uri "$releaseUrl/$Name" -UseBasicParsing -OutFile $archivePath
    }
    $actualHash = (Get-FileHash -LiteralPath $archivePath -Algorithm SHA256).Hash
    if ($actualHash -ne $match[0]) {
        throw "SHA-256 verification failed for $Name."
    }
    return $archivePath
}

function Expand-VerifiedFile($Archive, [string] $EntryName, [string] $Destination) {
    $entry = $Archive.GetEntry($EntryName)
    if ($null -eq $entry -or $entry.Length -eq 0) {
        throw "Expected file '$EntryName' is missing from the Godot archive."
    }
    [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $Destination)
}

function Test-GodotEditor([string] $Directory) {
    $editor = Join-Path $Directory 'godot.exe'
    $editorConsole = Join-Path $Directory 'godot_console.exe'
    if (-not [IO.File]::Exists($editor) -or -not [IO.File]::Exists($editorConsole)) {
        return $false
    }
    try {
        $reportedVersion = & $editorConsole --version 2>$null
        return $LASTEXITCODE -eq 0 -and "$reportedVersion" -match '^4\.5\.1\.stable\.official\.'
    } catch {
        return $false
    }
}

function Test-GodotTemplates {
    foreach ($fileName in $templateFiles) {
        $path = Join-Path $templateDir $fileName
        if (-not [IO.File]::Exists($path) -or (Get-Item -LiteralPath $path).Length -eq 0) {
            return $false
        }
    }
    return [IO.File]::ReadAllText((Join-Path $templateDir 'version.txt')).Trim() -eq $templateVersion
}

[void][IO.Directory]::CreateDirectory($toolchain)
$ignore = Join-Path $toolchain '.gdignore'
if (-not [IO.File]::Exists($ignore)) {
    [IO.File]::WriteAllText($ignore, '')
}

$lockPath = Join-Path $toolchain "godot-$version-windows-$hostArch.lock"
try {
    $installLock = [IO.File]::Open($lockPath, 'OpenOrCreate', 'Write', 'None')
} catch [IO.IOException] {
    throw "Could not lock '$lockPath'. If another installer is running, let it finish and retry. $($_.Exception.Message)"
}
try {
    $haveEditor = Test-GodotEditor $installation
    $haveTemplates = Test-GodotTemplates
    if (-not $haveEditor -or -not $haveTemplates) {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $stage = Join-Path $toolchain ('install-' + [Guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($stage)
        try {
            if (-not $haveEditor) {
                $editorName = "${archivePrefix}_$archiveArch"
                $archivePath = Get-VerifiedArchive "$editorName.exe.zip" $stage
                $archive = [IO.Compression.ZipFile]::OpenRead($archivePath)
                try {
                    Expand-VerifiedFile $archive "$editorName.exe" (Join-Path $stage 'godot.exe')
                    Expand-VerifiedFile $archive "${editorName}_console.exe" (Join-Path $stage 'godot_console.exe')
                } finally {
                    $archive.Dispose()
                }
                if (-not (Test-GodotEditor $stage)) {
                    throw "The downloaded Godot editor did not report version $version."
                }
            }
            if (-not $haveTemplates) {
                $archivePath = Get-VerifiedArchive "${archivePrefix}_export_templates.tpz" $stage
                $archive = [IO.Compression.ZipFile]::OpenRead($archivePath)
                try {
                    foreach ($fileName in $templateFiles) {
                        Expand-VerifiedFile $archive "templates/$fileName" (Join-Path $stage $fileName)
                    }
                } finally {
                    $archive.Dispose()
                }
                if ([IO.File]::ReadAllText((Join-Path $stage 'version.txt')).Trim() -ne $templateVersion) {
                    throw "The downloaded export templates did not report version $templateVersion."
                }
            }

            # Only publish files once all needed downloads and verification succeed.
            [void][IO.Directory]::CreateDirectory($installation)
            if (-not $haveEditor) {
                foreach ($fileName in @('godot.exe', 'godot_console.exe')) {
                    [IO.File]::Copy((Join-Path $stage $fileName), (Join-Path $installation $fileName), $true)
                }
            }
            if (-not $haveTemplates) {
                [void][IO.Directory]::CreateDirectory($templateDir)
                foreach ($fileName in $templateFiles) {
                    [IO.File]::Copy((Join-Path $stage $fileName), (Join-Path $templateDir $fileName), $true)
                }
            }
        } finally {
            [IO.Directory]::Delete($stage, $true)
        }
    }

    $portableMarker = Join-Path $installation '_sc_'
    if (-not [IO.File]::Exists($portableMarker)) {
        [IO.File]::WriteAllText($portableMarker, '')
    }
    foreach ($output in @('builds/linux', 'builds/windows')) {
        [void][IO.Directory]::CreateDirectory((Join-Path $repo $output))
    }
} finally {
    $installLock.Dispose()
}
Write-Host "Godot $version and the desktop export templates are ready."
Write-Host "Editor CLI: $console"
