[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$D2RPath
)

$ErrorActionPreference = 'Stop'

$gameRoot = [System.IO.Path]::GetFullPath($D2RPath)
$gameExe = Join-Path $gameRoot 'D2R.exe'
if (-not (Test-Path -LiteralPath $gameExe -PathType Leaf)) {
    throw "D2R.exe was not found in the specified directory: $gameRoot"
}

# Battle.net labels columns with type suffixes. Never alter the client's build record.
$info = Join-Path $gameRoot '.build.info'
$versions = @()
if (Test-Path -LiteralPath $info -PathType Leaf) {
    $lines = @(Get-Content -LiteralPath $info -Encoding UTF8)
    if ($lines.Count -ge 2) {
        $columns = @($lines[0].Split('|') | ForEach-Object { ($_ -split '!')[0] })
        $versions = @($lines | Select-Object -Skip 1 | ConvertFrom-Csv -Delimiter '|' -Header $columns |
            Where-Object { $_.Active -eq '1' -and $_.Version -match '\.\d{5,}$' } |
            ForEach-Object { $_.Version } | Sort-Object -Unique)
    }
}
if ($versions.Count -eq 1 -and $versions[0] -ne '3.4.95039') {
    throw "FarmHub requires CN 3.4.95039. Installed client is $($versions[0]). No files copied."
}
if ($versions.Count -ne 1) {
    Write-Warning 'Could not determine a single active client build. Confirm CN 3.4.95039 before launching.'
}
& (Join-Path $PSScriptRoot 'verify.ps1')

$source = Join-Path $PSScriptRoot 'mods\FarmHub'
$modsRoot = Join-Path $gameRoot 'mods'
$destination = Join-Path $modsRoot 'FarmHub'

New-Item -ItemType Directory -Path $modsRoot -Force | Out-Null
Copy-Item -LiteralPath $source -Destination $modsRoot -Recurse -Force

# Remove only the explicitly retired resources; the game then uses its originals.
$stashMerge = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'stash-merge-assets.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$buffLabels = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'buff-labels-assets.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$retiredFiles = @('data\hd\roomtiles\act_3_travincal_to_mephisto.json') + @($stashMerge.removedFiles) + @($buffLabels.removedFiles)
foreach ($retiredFile in $retiredFiles) {
    $retiredPath = Join-Path $destination "FarmHub.mpq\$retiredFile"
    if (Test-Path -LiteralPath $retiredPath -PathType Leaf) {
        Remove-Item -LiteralPath $retiredPath
    }
}

Write-Host "FarmHub installed to: $destination"
Write-Host 'Launch arguments (CN corpse display): -mod FarmHub -txt -assettestmode 1'
Write-Host 'Offline characters only. Read the save-data notes in README.md before first launch.'
