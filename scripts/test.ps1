[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'windows-build.ps1')

function Write-SilentWav {
    param([string]$Path)

    # Three seconds of 16 kHz, 16-bit mono PCM.
    $samples = [byte[]]::new(3 * 16000 * 2)
    $writer = [IO.BinaryWriter]::new([IO.File]::Create($Path))
    try {
        $writer.Write([Text.Encoding]::ASCII.GetBytes('RIFF'))
        $writer.Write([uint32](36 + $samples.Length))
        $writer.Write([Text.Encoding]::ASCII.GetBytes('WAVEfmt '))
        $writer.Write([uint32]16)
        $writer.Write([uint16]1)
        $writer.Write([uint16]1)
        $writer.Write([uint32]16000)
        $writer.Write([uint32]32000)
        $writer.Write([uint16]2)
        $writer.Write([uint16]16)
        $writer.Write([Text.Encoding]::ASCII.GetBytes('data'))
        $writer.Write([uint32]$samples.Length)
        $writer.Write($samples)
    } finally {
        $writer.Dispose()
    }
}

function Invoke-NativeMusicTest {
    param([string]$Name, [string[]]$Arguments, [switch]$AllowNoAudio)

    & (Join-Path $work "$Name.exe") @Arguments
    $code = $LASTEXITCODE
    if ($code -eq 77 -and $AllowNoAudio) {
        Write-Host "Skipped $Name ($($Arguments -join ', ')): no Windows audio output device."
    } elseif ($code -ne 0) {
        throw "$Name failed with exit code $code."
    }
}

$zip = Join-Path $root 'dist/superquail.music.qcplugin.zip'
if (-not (Test-Path -LiteralPath $zip -PathType Leaf)) {
    throw 'Run scripts/build.ps1 before testing the packaged plugin.'
}
$hash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
$checksum = (Get-Content -Raw -LiteralPath "$zip.sha256").TrimEnd("`r", "`n")
if ($checksum -cne "$hash  superquail.music.qcplugin.zip") {
    throw 'The package checksum does not match the ZIP.'
}

Initialize-Msvc
$build = Join-Path $root 'build'
$work = Join-Path $build ('test-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work -Force | Out-Null
try {
    $package = Join-Path $work 'package'
    [IO.Compression.ZipFile]::ExtractToDirectory($zip, $package)
    foreach ($file in 'manifest.json', 'music.dll', 'locales/en-US.json', 'locales/zh-CN.json',
        'web/index.html', 'web/assets/app.js', 'web/assets/app.css') {
        if (-not (Test-Path -LiteralPath (Join-Path $package $file) -PathType Leaf)) {
            throw "Package is missing $file."
        }
    }
    $manifest = Get-Content -Raw -LiteralPath (Join-Path $package 'manifest.json') | ConvertFrom-Json
    if ($manifest.id -cne 'superquail.music' -or $manifest.runtime -cne 'dll' -or $manifest.abiVersion -ne 2) {
        throw 'The packaged manifest has the wrong plugin ID, runtime or ABI version.'
    }

    $fixtures = Join-Path $root 'fixtures'
    foreach ($file in 'snapshot-success.json', 'snapshot-empty.json', 'snapshot-error.json') {
        $snapshot = Get-Content -Raw -LiteralPath (Join-Path $fixtures $file) | ConvertFrom-Json -AsHashtable
        if ($snapshot -isnot [Collections.IDictionary]) {
            throw "$file must be a JSON object."
        }
    }
    $messages = Get-Content -Raw -LiteralPath (Join-Path $fixtures 'messages-sample.json') | ConvertFrom-Json -AsHashtable
    foreach ($section in 'pageToPlugin', 'pluginToPageReply', 'pluginToHost', 'nativeControlToPlugin') {
        if (-not $messages.Contains($section)) {
            throw "messages-sample.json is missing $section."
        }
    }
    Invoke-MusicFrontendBuild -WebDir (Join-Path $root 'web') -OutputDir (Join-Path $work 'frontend-check')

    $include = Join-Path $root 'include'
    $native = Join-Path $root 'native'
    foreach ($name in 'music_bvid_test', 'music_aac_playback_test', 'music_playback_stall_test', 'music_abi_smoke_test') {
        $source = Join-Path $root "tests/$name.cpp"
        $output = Join-Path $work $name
        & cl.exe /nologo /W4 /WX /std:c++17 /EHsc /O2 /MT /utf-8 "/I$include" "/I$native" "/Fo$output.obj" $source /link /MACHINE:X64 "/OUT:$output.exe"
        if ($LASTEXITCODE -ne 0) {
            throw "Compilation of $name failed with exit code $LASTEXITCODE."
        }
    }

    $aac = Join-Path $fixtures 'silence-fragmented.m4a'
    if (-not (Test-Path -LiteralPath $aac -PathType Leaf)) {
        throw 'Missing the AAC playback fixture.'
    }
    $wav = Join-Path $work 'silence.wav'
    Write-SilentWav -Path $wav
    Invoke-NativeMusicTest -Name 'music_bvid_test'
    Invoke-NativeMusicTest -Name 'music_aac_playback_test' -Arguments $aac -AllowNoAudio
    foreach ($mode in 'device', 'software', 'fail-restart') {
        Invoke-NativeMusicTest -Name 'music_playback_stall_test' -Arguments @($wav, $mode) -AllowNoAudio
    }
    Invoke-NativeMusicTest -Name 'music_playback_stall_test' -Arguments @($aac, 'fail-restart') -AllowNoAudio
    Invoke-NativeMusicTest -Name 'music_abi_smoke_test' -Arguments (Join-Path $package 'music.dll')
} finally {
    Remove-MusicBuildWork -Directory $work -Parent $build
}
