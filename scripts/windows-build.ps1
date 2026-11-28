function Initialize-Msvc {
    if (-not (Get-Command cl.exe -ErrorAction SilentlyContinue) -or
        ($env:VSCMD_ARG_TGT_ARCH -and $env:VSCMD_ARG_TGT_ARCH -notin 'x64', 'amd64')) {
        $locator = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
        if (-not (Test-Path -LiteralPath $locator -PathType Leaf)) {
            throw 'Visual Studio 2022 with the C++ x64 build tools is required.'
        }
        $installation = & $locator -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
        if ($LASTEXITCODE -ne 0 -or -not $installation) {
            throw 'Visual Studio C++ x64 build tools were not found.'
        }
        $developerShell = Join-Path $installation 'Common7/Tools/Launch-VsDevShell.ps1'
        & $developerShell -Arch amd64 -HostArch amd64 -SkipAutomaticLocation
    }
    if (-not (Get-Command cl.exe -ErrorAction SilentlyContinue)) {
        throw 'The Visual Studio developer shell could not locate cl.exe.'
    }
}

function Invoke-MusicFrontendBuild {
    param([string]$WebDir, [string]$OutputDir)

    if (-not (Get-Command pnpm -ErrorAction SilentlyContinue)) {
        throw 'Node.js 24 and pnpm 12 are required.'
    }
    $previousOutput = $env:QUAILCRATE_MUSIC_WEB_OUT_DIR
    try {
        $env:QUAILCRATE_MUSIC_WEB_OUT_DIR = $OutputDir
        & pnpm --dir $WebDir build
        if ($LASTEXITCODE -ne 0) {
            throw "Music frontend build failed with exit code $LASTEXITCODE."
        }
    } finally {
        $env:QUAILCRATE_MUSIC_WEB_OUT_DIR = $previousOutput
    }
}

function Remove-MusicBuildWork {
    param([string]$Directory, [string]$Parent)

    $item = Get-Item -LiteralPath $Directory -Force
    $root = Get-Item -LiteralPath $Parent -Force
    if (-not $item.PSIsContainer -or -not $root.PSIsContainer -or
        $item.Parent.FullName -ne $root.FullName -or
        (($item.Attributes -bor $root.Attributes) -band [IO.FileAttributes]::ReparsePoint)) {
        throw "Expected a regular work directory immediately below $Parent."
    }
    Remove-Item -LiteralPath $item.FullName -Recurse -Force
}
