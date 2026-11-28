[CmdletBinding()]
param(
    [string]$Version,
    [string]$InstallLocal
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'windows-build.ps1')

function Install-LocalMusicPackage {
    param([string]$Stage, [string]$HostDirectory)

    $hostRoot = Get-Item -LiteralPath $HostDirectory -Force
    if (-not $hostRoot.PSIsContainer -or ($hostRoot.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'InstallLocal must be a regular QuailCrate working directory.'
    }
    $data = Join-Path $hostRoot.FullName 'data'
    $packages = Join-Path $data 'user-plugins'
    $cache = Join-Path $data 'cache'
    foreach ($directory in $data, $packages, $cache) {
        $item = New-Item -ItemType Directory -Path $directory -Force
        if (-not $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Expected a regular QuailCrate data directory: $directory"
        }
    }
    $destination = Join-Path $packages 'superquail.music'
    $previous = Get-Item -LiteralPath $destination -Force -ErrorAction SilentlyContinue
    if ($null -ne $previous) {
        if (-not $previous.PSIsContainer -or ($previous.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Expected a regular plugin directory: $destination"
        }
        $current = Get-Content -Raw -LiteralPath (Join-Path $destination 'manifest.json') | ConvertFrom-Json
        if ($current.id -cne 'superquail.music') {
            throw "The destination contains a different plugin: $destination"
        }
    }
    $work = Join-Path $cache ('music-local-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $work | Out-Null
    $incoming = Join-Path $work 'new'
    $backup = Join-Path $work 'old'
    $canClean = $true
    try {
        Copy-Item -LiteralPath $Stage -Destination $incoming -Recurse
        if ($null -ne $previous) {
            [IO.Directory]::Move($destination, $backup)
        }
        try {
            [IO.Directory]::Move($incoming, $destination)
        } catch {
            if ($null -ne $previous) {
                $canClean = $false
                [IO.Directory]::Move($backup, $destination)
                $canClean = $true
            }
            throw
        }
    } finally {
        if ($canClean) {
            Remove-MusicBuildWork -Directory $work -Parent $cache
        } else {
            Write-Warning "The previous plugin is still available at $backup."
        }
    }
    Write-Host "Installed $destination. Rescan plugins in QuailCrate."
}

$manifest = Get-Content -Raw -LiteralPath (Join-Path $root 'package/manifest.json') | ConvertFrom-Json
if ($PSBoundParameters.ContainsKey('Version')) {
    $number = '(?:0|[1-9][0-9]*)'
    $identifiers = '[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*'
    $semver = '\A{0}\.{0}\.{0}(?:-(?<prerelease>{1}))?(?:\+{1})?\z' -f $number, $identifiers
    if ($Version -cnotmatch $semver -or ($Matches.prerelease -split '\.' -match '^0[0-9]+$')) {
        throw 'Version must be a semantic version such as 0.2.0 or 0.2.0-alpha.1.'
    }
    $manifest.version = $Version
}

if (-not (Get-Command pnpm -ErrorAction SilentlyContinue)) {
    throw 'Node.js 24 and pnpm 12 are required.'
}
Initialize-Msvc
$build = Join-Path $root 'build'
$dist = Join-Path $root 'dist'
$work = Join-Path $build ('package-' + [guid]::NewGuid().ToString('N'))
$stage = Join-Path $work 'stage'
New-Item -ItemType Directory -Path $stage, $dist -Force | Out-Null
try {
    $web = Join-Path $root 'web'
    & pnpm --dir $web install --frozen-lockfile
    if ($LASTEXITCODE -ne 0) {
        throw "Music frontend dependency installation failed with exit code $LASTEXITCODE."
    }
    Invoke-MusicFrontendBuild -WebDir $web -OutputDir (Join-Path $stage 'web')

    $include = Join-Path $root 'include'
    $native = Join-Path $root 'native'
    $source = Join-Path $native 'music_plugin.cpp'
    $dll = Join-Path $stage 'music.dll'
    $object = Join-Path $work 'music.obj'
    $importLibrary = Join-Path $work 'music.lib'
    & cl.exe /nologo /W4 /WX /std:c++17 /EHsc /O2 /LD /MT /utf-8 "/I$include" "/I$native" "/Fo$object" $source /link /MACHINE:X64 "/OUT:$dll" "/IMPLIB:$importLibrary" winhttp.lib crypt32.lib mfplat.lib mfreadwrite.lib mfuuid.lib ole32.lib winmm.lib
    if ($LASTEXITCODE -ne 0) {
        throw "Native music plugin compilation failed with exit code $LASTEXITCODE."
    }

    $manifest | ConvertTo-Json -Depth 16 | Set-Content -LiteralPath (Join-Path $stage 'manifest.json') -Encoding utf8NoBOM
    Copy-Item -LiteralPath (Join-Path $root 'package/locales') -Destination (Join-Path $stage 'locales') -Recurse

    $archive = 'superquail.music.qcplugin.zip'
    $zip = Join-Path $work $archive
    [IO.Compression.ZipFile]::CreateFromDirectory($stage, $zip, [IO.Compression.CompressionLevel]::Optimal, $false)
    $hash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
    Set-Content -LiteralPath "$zip.sha256" -Value "$hash  $archive" -Encoding utf8NoBOM
    Move-Item -LiteralPath $zip, "$zip.sha256" -Destination $dist -Force
    Write-Host "Built $archive and $archive.sha256 in $dist."

    if ($InstallLocal) {
        Install-LocalMusicPackage -Stage $stage -HostDirectory $InstallLocal
    }
} finally {
    Remove-MusicBuildWork -Directory $work -Parent $build
}
