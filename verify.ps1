$ErrorActionPreference = 'Stop'
# Release ZIPs contain the finished resources and a client record, without raw CASC originals.
$releaseFile = Join-Path $PSScriptRoot 'release-info.json'
$sourceBuild = -not (Test-Path -LiteralPath $releaseFile -PathType Leaf)
if (-not $sourceBuild) {
    $release = Get-Content -LiteralPath $releaseFile -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($release.product -ne 'osic' -or $release.client -ne '3.4.95039' -or $release.files -ne 188 -or
        $release.buildConfig -ne '21b8dcd36b569e3751cb06ecad808de4') {
        throw 'Unexpected FarmHub release metadata.'
    }
}

$tablePath = Join-Path $PSScriptRoot 'mods\FarmHub\FarmHub.mpq\data\global\excel\actinfo.txt'
$manifestPath = Join-Path $PSScriptRoot 'mods\FarmHub\FarmHub.mpq\modinfo.json'
$dataVersionPath = Join-Path $PSScriptRoot 'mods\FarmHub\FarmHub.mpq\data\global\DataVersionBuild.txt'
$mainMenuPath = Join-Path $PSScriptRoot 'mods\FarmHub\FarmHub.mpq\data\global\ui\layouts\mainmenupanelhd.json'
$travincalPath = Join-Path $PSScriptRoot 'mods\FarmHub\FarmHub.mpq\data\hd\env\preset\act3\travincal\travn.json'
$quickStartSpritePath = Join-Path $PSScriptRoot 'mods\FarmHub\FarmHub.mpq\data\hd\global\ui\panel\message\QuickStart.sprite'
$quickStartLowEndSpritePath = Join-Path $PSScriptRoot 'mods\FarmHub\FarmHub.mpq\data\hd\global\ui\panel\message\QuickStart.lowend.sprite'
$pauseMenuPath = Join-Path $PSScriptRoot 'mods\FarmHub\FarmHub.mpq\data\global\ui\layouts\pauselayouthd.json'
$gardenPauseMenuPath = Join-Path $PSScriptRoot 'mods\FarmHub\FarmHub.mpq\data\global\ui\layouts\pauselayoutgardenhd.json'

$manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
if ($manifest.name -ne 'FarmHub' -or $manifest.savepath -ne '../') {
    throw 'modinfo.json does not contain the expected values.'
}

$dataVersionBytes = [System.IO.File]::ReadAllBytes($dataVersionPath)
$expectedDataVersionBytes = [System.Text.Encoding]::ASCII.GetBytes('95039')
if ($dataVersionBytes.Length -ne $expectedDataVersionBytes.Length -or
    (Compare-Object $dataVersionBytes $expectedDataVersionBytes -SyncWindow 0)) {
    throw 'DataVersionBuild.txt must be exactly five ASCII bytes: 95039 (no BOM or newline).'
}

$rows = @(Import-Csv -LiteralPath $tablePath -Delimiter "`t")
if ($rows.Count -ne 5) {
    throw "actinfo.txt must contain 5 data rows; found $($rows.Count)."
}

$headers = @((Get-Content -LiteralPath $tablePath -TotalCount 1) -split "`t")
if ($headers.Count -ne 21) {
    throw "actinfo.txt must contain 21 columns; found $($headers.Count)."
}

foreach ($row in $rows) {
    foreach ($column in $headers) {
        if ($null -eq $row.$column) {
            throw "Act $($row.act) is missing column: $column"
        }
    }
}

$act4 = $rows | Where-Object act -eq '4'
$expectedFarmTargets = @(
    'Act 1 - Wilderness 5',
    'Act 1 - Catacombs 2',
    'Act 2 - Arcane',
    'Act 3 - Travincal',
    'Act 3 - Mephisto 2',
    'Act 5 - Baal Temple 2'
)
$actualFarmTargets = 4..9 | ForEach-Object { $act4."waypoint$_" }
if (Compare-Object $expectedFarmTargets $actualFarmTargets) {
    throw 'The Act IV farming destination mapping is incorrect.'
}

$returnActs = @('1', '2', '3', '5')
foreach ($act in $returnActs) {
    $row = $rows | Where-Object act -eq $act
    $hasReturn = 1..9 | Where-Object { $row."waypoint$_" -eq 'Act 4 - Town' }
    if (-not $hasReturn) {
        throw "Act $act has no return slot pointing to the Act IV town."
    }
}

$mainMenuText = Get-Content -LiteralPath $mainMenuPath -Raw
if ($mainMenuText -notmatch 'CharacterSelect:LoadCharacter:2' -or
    $mainMenuText -notmatch '"name"\s*:\s*"InvisibleHellStart"' -or
    $mainMenuText -notmatch 'PANEL\\\\message\\\\QuickStart') {
    throw 'The character-select quick Hell configuration is missing or incorrect.'
}
$quickHellMatches = [regex]::Matches($mainMenuText, 'CharacterSelect:LoadCharacter:2')
if ($quickHellMatches.Count -ne 1 -or
    $mainMenuText -match '点击角色快速开始|点击角色快速开房|focusIndicatorFilename') {
    throw 'The character-select layout must contain one invisible Hell shortcut and no visible quick-start label.'
}

$expectedTransparentSpriteHashes = @{
    $quickStartSpritePath = '6239C8950ACE6EBBA481A662175BD121222B2ED3069E95A0CD009078769D2917'
    $quickStartLowEndSpritePath = 'A40B272002F7FE18B91C9EB841DF5C100B321DE5651AABF9394EFE37D9E2D12E'
}
foreach ($spritePath in $expectedTransparentSpriteHashes.Keys) {
    $actualHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $spritePath).Hash
    if ($actualHash -ne $expectedTransparentSpriteHashes[$spritePath]) {
        throw "The quick-start sprite is not the expected fully transparent image: $spritePath"
    }
}

foreach ($currentPauseMenuPath in @($pauseMenuPath, $gardenPauseMenuPath)) {
    $pauseMenuText = Get-Content -LiteralPath $currentPauseMenuPath -Raw
    if ($pauseMenuText -notmatch '"type"\s*:\s*"ButtonWidget"\s*,\s*"name"\s*:\s*"FastExitBackground"' -or
        $pauseMenuText -notmatch '(?s)"name"\s*:\s*"FastExitBackground".*?"fitToParent"\s*:\s*true.*?"onClickMessage"\s*:\s*"PausePanelMessage:ExitGame"') {
        throw "The pause-menu background quick-exit configuration is missing or incorrect: $currentPauseMenuPath"
    }
}

$travincalInfo = Get-Item -LiteralPath $travincalPath
if ($travincalInfo.Length -lt 1000000) {
    throw 'The Travincal open-layout file is missing or unexpectedly small.'
}

$navigation = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'navigation-assets.json') -Raw | ConvertFrom-Json
$modRoot = Join-Path $PSScriptRoot 'mods\FarmHub\FarmHub.mpq'
foreach ($removedFile in $navigation.removedFiles) {
    if (Test-Path -LiteralPath (Join-Path $modRoot $removedFile)) {
        throw "Removed navigation override still exists: $removedFile"
    }
}
foreach ($file in $navigation.files.PSObject.Properties) {
    $assetPath = Join-Path $modRoot $file.Name
    if ((Get-FileHash -LiteralPath $assetPath -Algorithm SHA256).Hash -ne $file.Value) {
        throw "Navigation asset hash mismatch: $($file.Name)"
    }
}
foreach ($tile in $navigation.entranceTiles) {
    $scene = Get-Content -LiteralPath (Join-Path $modRoot "data/hd/roomtiles/$tile.json") -Raw | ConvertFrom-Json
    $beam = @($scene.entities | Where-Object name -eq 'FarmHubEntranceBeam')
    if ($beam.Count -ne 1 -or $beam[0].components.filename -notcontains 'data/hd/vfx/particles/overlays/object/horadric_light/fx_horadric_light.particles') {
        throw "Entrance beam missing: $tile"
    }
    if ($scene.entities.components.prefab -notcontains 'data/hd/env/porory/beacon/pf_beacon_downstairs.json') {
        throw "Entrance beacon missing: $tile"
    }
}
$sceneCounts = @{ n = 998; e = 1042; s = 1026; w = 1049 }
if ($navigation.build -ne '95039' -or @($navigation.directionAngles.PSObject.Properties).Count -ne 4) {
    throw 'Missing CN 95039 Wild Temple layouts.'
}
foreach ($direction in $navigation.directionAngles.PSObject.Properties) {
    $scene = Get-Content -LiteralPath (Join-Path $modRoot "data/hd/env/preset/expansion/wildtemple/nihl$($direction.Name).json") -Raw | ConvertFrom-Json
    $arrows = @($scene.entities | Where-Object name -like 'FarmHubNihlathakArrow*')
    $particle = "data/hd/directionarrows/particles/directionarrows_$($direction.Value).particles"
    if ($scene.entities.Count -ne ($sceneCounts[$direction.Name] + 11) -or
        $arrows.Count -ne 11 -or @($scene.entities.id | Sort-Object -Unique).Count -ne $scene.entities.Count) {
        throw "Nihlathak arrows are missing or have duplicate IDs: $($direction.Name)"
    }
    foreach ($arrow in $arrows) {
        if ($arrow.components.filename -notcontains $particle) {
            throw "Incorrect Nihlathak direction: $($direction.Name)"
        }
    }
    if ($scene.dependencies.particles.path -notcontains $particle) {
        throw "Nihlathak particle dependency missing: $($direction.Name)"
    }
}
$runeAudio = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'rune-audio-assets.json') -Raw | ConvertFrom-Json
foreach ($file in $runeAudio.files.PSObject.Properties) {
    if ((Get-FileHash -LiteralPath (Join-Path $modRoot $file.Name)).Hash -ne $file.Value) {
        throw "Rune audio asset hash mismatch: $($file.Name)"
    }
}
$misc = @(Import-Csv -LiteralPath (Join-Path $modRoot 'data/global/excel/misc.txt') -Delimiter "`t")
$sounds = @(Import-Csv -LiteralPath (Join-Path $modRoot 'data/global/excel/sounds.txt') -Delimiter "`t")
if ($misc.Count -ne $runeAudio.miscRows -or $sounds.Count -ne $runeAudio.soundRows) {
    throw 'Rune audio table row counts are incorrect.'
}
foreach ($rune in $runeAudio.runes) {
    $item = @($misc | Where-Object code -eq $rune.code)
    $sound = @($sounds | Where-Object Sound -eq $rune.sound)
    if ($item.Count -ne 1 -or $item[0].dropsound -ne $rune.sound -or $item[0].usesound -ne 'item_rune') {
        throw "Rune drop/use sound mapping incorrect: $($rune.code)"
    }
    if ($sound.Count -ne 1 -or $sound[0].FileName -ne "item\$($rune.sound).flac" -or
        $sound[0].Channel -ne 'sfx/items_hd' -or $sound[0].Loop -ne '0' -or $sound[0].Redirect -ne '') {
        throw "Rune sound definition incorrect: $($rune.sound)"
    }
    $soundId = $sound[0].'*Index'
    if (@($sounds | Where-Object { $_.'*Index' -eq $soundId }).Count -ne 1) {
        throw "Rune audio sound ID collision: $soundId"
    }
}
foreach ($item in $misc) {
    if ($item.code -match '^r(0[1-9]|1[0-9]|2[0-5])$' -and $item.dropsound -ne 'item_rune') {
        throw "Low rune sound was unexpectedly changed: $($item.code)"
    }
}
$visibility = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'farming-visibility-assets.json') -Raw | ConvertFrom-Json
foreach ($file in $visibility.files.PSObject.Properties) {
    if ((Get-FileHash -LiteralPath (Join-Path $modRoot $file.Name)).Hash -ne $file.Value) {
        throw "Farming visibility asset hash mismatch: $($file.Name)"
    }
}
$states = @(Import-Csv -LiteralPath (Join-Path $modRoot 'data/global/excel/states.txt') -Delimiter "`t")
$usedCorpse = @($states | Where-Object state -eq 'corpse_noselect')
if ($usedCorpse.Count -ne 1 -or $usedCorpse[0].'*ID' -ne '118' -or $usedCorpse[0].hide -ne '1') {
    throw 'Used corpse visibility state is incorrect.'
}
$borders = Get-Content -LiteralPath (Join-Path $modRoot 'data/global/ui/layouts/panelborderspanelhd.json') -Raw | ConvertFrom-Json
if ($borders.type -ne 'BordersPanel' -or $borders.children.Count -ne 2 -or
    @($borders.children | Where-Object { $_.children.Count -ne 0 }).Count -ne 0 -or
    $borders.children[0].name -ne 'LeftAnchor' -or $borders.children[1].name -ne 'RightAnchor') {
    throw 'Panel borders or mouse click catchers are still present.'
}
$stashMerge = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot 'stash-merge-assets.json'), [System.Text.Encoding]::UTF8) | ConvertFrom-Json
foreach ($file in $stashMerge.files.PSObject.Properties) {
    if ((Get-FileHash -LiteralPath (Join-Path $modRoot $file.Name)).Hash -ne $file.Value) {
        throw "Stash merge asset hash mismatch: $($file.Name)"
    }
}
foreach ($removedFile in $stashMerge.removedFiles) {
    if (Test-Path -LiteralPath (Join-Path $modRoot $removedFile)) {
        throw "Retired stash resource still exists: $removedFile"
    }
}
$bank = [System.IO.File]::ReadAllText((Join-Path $modRoot 'data/global/ui/layouts/bankexpansionlayouthd.json'), [System.Text.Encoding]::UTF8) | ConvertFrom-Json
$bankGroup = { param($name) @($bank.children | Where-Object name -eq $name) }
$bankTabs = @(& $bankGroup 'BankTabs')
if ($bankTabs.Count -ne 1 -or $bankTabs[0].fields.tabCount -ne 3 -or $bankTabs[0].fields.textStrings[2] -ne $stashMerge.tabLabel) {
    throw 'The merged stash tab bar is incorrect.'
}
$stashGrid = @((& $bankGroup 'basicstash_container')[0].children | Where-Object name -eq 'grid')
if ($stashGrid.Count -ne 1 -or $stashGrid[0].fields.cellCount.x -ne 10 -or $stashGrid[0].fields.cellCount.y -ne 10) {
    throw 'The personal and shared stash grid must stay 10x10.'
}
foreach ($emptyGroup in @('advancedstash_materials', 'advancedstash_runes')) {
    if (@((& $bankGroup $emptyGroup)[0].children).Count -ne 0) {
        throw "Merged stash source group must stay empty: $emptyGroup"
    }
}
$slotCodes = @((& $bankGroup 'advancedstash_gems')[0].children | ForEach-Object { $_.fields.itemCode })
$stackableCodes = @($misc | Where-Object AdvancedStashStackable -eq '1' | ForEach-Object code)
if ($slotCodes.Count -ne $stashMerge.slotCount -or @($slotCodes | Select-Object -Unique).Count -ne $slotCodes.Count -or
    (Compare-Object $slotCodes $stackableCodes)) {
    throw 'The merged stash slots do not match the stackable items in misc.txt.'
}
$cubeWidgets = @((& $bankGroup 'advancedstash_horadriccube')[0].children)
$autoTransmute = @($cubeWidgets | Where-Object name -eq 'auto_convert_container')
if ($autoTransmute.Count -ne 1 -or $autoTransmute[0].children[0].fields.onClickMessage -ne 'PanelManager:TogglePanel:CALL/mymodConvertAutoStart') {
    throw 'The auto-transmute toggle is missing or incorrect.'
}
$autoStart = Get-Content -LiteralPath (Join-Path $modRoot 'data/global/ui/layouts/CALL/mymodConvertAutoStarthd.json') -Raw | ConvertFrom-Json
$autoStep = Get-Content -LiteralPath (Join-Path $modRoot 'data/global/ui/layouts/CALL/mymodConverthd.json') -Raw | ConvertFrom-Json
if ($autoStart.name -ne 'CALL/mymodConvertAutoStart' -or $autoStep.name -ne 'CALL/mymodConvert' -or
    @($autoStep.children | Where-Object { $_.fields.message -eq 'BankPanelMessage:Convert' -and $_.fields.time -eq $stashMerge.transmuteIntervalSeconds }).Count -ne 1) {
    throw 'The auto-transmute timer panels are incorrect.'
}
$buffLabels = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'buff-labels-assets.json') -Raw | ConvertFrom-Json
if ($sourceBuild) {
    foreach ($file in $buffLabels.originalSha256.PSObject.Properties) {
        if ((Get-FileHash -LiteralPath (Join-Path $PSScriptRoot ".original-build-95039/$($file.Name)")).Hash -ne $file.Value) {
            throw "Buff overlay baseline mismatch: $($file.Name)"
        }
    }
}
foreach ($removedFile in $buffLabels.removedFiles) {
    if (Test-Path -LiteralPath (Join-Path $modRoot $removedFile)) {
        throw "Retired buff label still exists: $removedFile"
    }
}
foreach ($file in $buffLabels.files.PSObject.Properties) {
    if ((Get-FileHash -LiteralPath (Join-Path $modRoot $file.Name)).Hash -ne $file.Value) {
        throw "Buff label asset hash mismatch: $($file.Name)"
    }
}
foreach ($label in $buffLabels.labels.PSObject.Properties) {
    $warcry = @($states | Where-Object state -eq $label.Name)
    if ($warcry.Count -ne 1 -or $warcry[0].overlay1 -ne $label.Name) {
        throw "Buff label state no longer uses its vanilla overlay: $($label.Name)"
    }
    $overlay = Get-Content -LiteralPath (Join-Path $modRoot $label.Value.overlay) -Raw | ConvertFrom-Json
    $particle = @($overlay.entities.components | Where-Object type -eq 'VfxDefinitionComponent')
    if ($overlay.type -ne 'OverlayDefinition' -or $particle.Count -ne 1 -or
        $particle[0].filename -ne $label.Value.particle -or -not $particle[0].hardKillOnDestroy -or
        $overlay.dependencies.particles.path -notcontains $particle[0].filename -or
        -not (Test-Path -LiteralPath (Join-Path $modRoot $particle[0].filename) -PathType Leaf)) {
        throw "Buff label overlay is incorrect: $($label.Name)"
    }
    $transform = @($overlay.entities.components | Where-Object type -eq 'TransformDefinitionComponent')
    if ($transform.Count -ne 1 -or $transform[0].position.x -ne 122 -or
        $transform[0].position.y -ne 95 -or $transform[0].position.z -ne 116 -or
        $transform[0].scale.x -ne 1 -or $transform[0].scale.y -ne 1 -or $transform[0].scale.z -ne 1 -or
        -not $transform[0].inheritOnlyPosition -or
        $overlay.dependencies.textures.path -notcontains $label.Value.texture) {
        throw "MDM3C buff transform/texture mismatch: $($label.Name)"
    }
    foreach ($asset in @($label.Value.particle, $label.Value.texture)) {
        if ((Get-FileHash -LiteralPath (Join-Path $modRoot $asset)).Hash -ne $buffLabels.sourceSha256.$asset) {
            throw "MDM3C source asset is not byte-identical: $asset"
        }
    }
    $particleBytes = [IO.File]::ReadAllBytes((Join-Path $modRoot $label.Value.particle))
    if (-not [Text.Encoding]::ASCII.GetString($particleBytes).Contains("__sampler_0=$($label.Value.texture)")) {
        throw "MDM3C buff texture sampler mismatch: $($label.Name)"
    }
}
$itemLabelsPath = Join-Path $PSScriptRoot 'item-labels-assets.json'
if (Test-Path -LiteralPath $itemLabelsPath -PathType Leaf) {
    $itemLabels = [System.IO.File]::ReadAllText($itemLabelsPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
    foreach ($file in $itemLabels.files.PSObject.Properties) {
        if ((Get-FileHash -LiteralPath (Join-Path $modRoot $file.Name)).Hash -ne $file.Value) {
            throw "Item label strings hash mismatch: $($file.Name)"
        }
    }
}
$hydraHide = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'hydra-display-assets.json') -Raw | ConvertFrom-Json
foreach ($file in $hydraHide.files.PSObject.Properties) {
    if ((Get-FileHash -LiteralPath (Join-Path $modRoot $file.Name)).Hash -ne $file.Value) {
        throw "Hydra hide asset hash mismatch: $($file.Name)"
    }
}
$hdMissiles = [System.IO.File]::ReadAllText((Join-Path $modRoot 'data/hd/missiles/missiles.json'), [System.Text.Encoding]::UTF8) | ConvertFrom-Json
if ($hdMissiles.hydra -ne 'icebolt' -or $hdMissiles.firebolt -ne 'firebolt' -or $hdMissiles.icebolt -ne 'icebolt') {
    throw 'Only the hydra missile may use the Ice Bolt look; Fire Bolt and Ice Bolt must keep their models.'
}
foreach ($hydraFile in $hydraHide.removedEntities.PSObject.Properties.Name) {
    $hydraUnit = [System.IO.File]::ReadAllText((Join-Path $modRoot $hydraFile), [System.Text.Encoding]::UTF8) | ConvertFrom-Json
    if (@($hydraUnit.entities).Count -ne 1 -or $hydraUnit.entities[0].name -ne 'entity_root') {
        throw "Hydra unit must keep only entity_root: $hydraFile"
    }
}
$clientUpdate = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'client-update-assets.json') -Raw -Encoding UTF8 | ConvertFrom-Json
if ($clientUpdate.build -ne '95039' -or @($clientUpdate.originalSha256.PSObject.Properties).Count -ne 37 -or
    @($clientUpdate.files.PSObject.Properties).Count -ne 61) {
    throw 'Client update audit is incomplete or has the wrong build.'
}
if ($sourceBuild) {
    foreach ($file in $clientUpdate.originalSha256.PSObject.Properties) {
        if ((Get-FileHash -LiteralPath (Join-Path $PSScriptRoot "$($clientUpdate.baseline)/$($file.Name)")).Hash -ne $file.Value) {
            throw "Current client baseline hash mismatch: $($file.Name)"
        }
    }
}
foreach ($file in $clientUpdate.files.PSObject.Properties) {
    if ((Get-FileHash -LiteralPath (Join-Path $modRoot $file.Name)).Hash -ne $file.Value) {
        throw "Current client output hash mismatch: $($file.Name)"
    }
}
# The 61 original CN migration outputs and the later D2RNav overlay must be disjoint.
$routes = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'routes-assets.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$resolve = 'data/hd/shaders/ps_transparent_resolve.bin'
$expectedRoutes = '6/20/0,20/21/0,21/22/1,22/23/1,23/24/1,24/25/1,25/142/1,46/162/0,74/154/0,101/102/0,123/124/1'
$actualRoutes = ($routes.routes | ForEach-Object { "$($_.area)/$($_.target)/$($_.slot)" }) -join ','
if ($routes.build -ne '95039' -or $actualRoutes -ne $expectedRoutes -or
    $routes.packageSha256 -ne '15fb2d52b47487c18b4f9e6616858852acb53f63769b9458d1861a20e57e390f' -or
    @($routes.files.PSObject.Properties).Count -ne 127 -or
    $routes.files.'data/hd/shaders/cs_light_bin_c.bin' -ne 'a47e6940525fd8516eb8211b8623e349627aaad1dbadcd425134d55821fdeaeb' -or
    $routes.files.'data/hd/shaders/cs_light_grid_c.bin' -ne 'df870fd7d3f73b6b188edd4d2a9d744d8ec7409785066d17feca10aa7b35f964' -or
    -not $routes.files.$resolve -or $routes.files.$resolve -eq $routes.originalSha256.$resolve) {
    throw 'Expected the FarmHub route arrows with the pinned D2RNav Head 2.1.0 compute shaders.'
}
if ((Get-FileHash -LiteralPath (Join-Path $PSScriptRoot 'shaders/routes.hlsl')).Hash -ne $routes.shaderSourceSha256) {
    throw 'Route shader source changed. Rebuild with build-routes.py.'
}
foreach ($file in $routes.files.PSObject.Properties) {
    if ($clientUpdate.files.PSObject.Properties.Name -contains $file.Name -or
        $file.Name -notmatch '^data/(hd/|global/tiles/)' -or
        (Get-FileHash -LiteralPath (Join-Path $modRoot $file.Name)).Hash -ne $file.Value) {
        throw "Unexpected or modified Route navigation resource: $($file.Name)"
    }
}
# Head 2.1.0 has one Resolve permutation. Check its declared length and DXBC payload.
$resolveBytes = [IO.File]::ReadAllBytes((Join-Path $modRoot $resolve))
$codeOffset = 236
if ([Text.Encoding]::ASCII.GetString($resolveBytes, 0, 8) -ne 'SHADSHAD' -or
    [BitConverter]::ToUInt32($resolveBytes, 24) -ne $resolveBytes.Length -or
    [Text.Encoding]::ASCII.GetString($resolveBytes, $codeOffset, 4) -ne 'DXBC' -or
    [BitConverter]::ToUInt32($resolveBytes, $codeOffset + 24) -ne ($resolveBytes.Length - $codeOffset)) {
    throw 'Invalid Route Resolve shader package.'
}
$hasher = [Security.Cryptography.SHA256]::Create()
try {
    $codeHash = $hasher.ComputeHash($resolveBytes, $codeOffset, $resolveBytes.Length - $codeOffset)
    if ([BitConverter]::ToString($codeHash).Replace('-', '') -ne $routes.shaderBytecodeSha256) {
        throw 'The embedded Route Resolve shader differs from the FXC output.'
    }
} finally {
    $hasher.Dispose()
}
if (Test-Path -LiteralPath (Join-Path $modRoot 'data/hd/character/enemy/councilmember1.json')) {
    throw 'Updated council model must be loaded from the client, without a stale override.'
}
if ($sourceBuild) {
    $originalNames = @(Get-Content -LiteralPath (Join-Path $PSScriptRoot "$($clientUpdate.baseline)/data/local/lng/strings/item-names.json") -Raw -Encoding UTF8 | ConvertFrom-Json)
    $modNames = @(Get-Content -LiteralPath (Join-Path $modRoot 'data/local/lng/strings/item-names.json') -Raw -Encoding UTF8 | ConvertFrom-Json)
    if ($originalNames.Count -ne $modNames.Count) { throw 'Item name entry count changed.' }
    for ($i = 0; $i -lt $originalNames.Count; $i++) {
        foreach ($field in $originalNames[$i].PSObject.Properties) {
            if ($field.Name -ne 'zhCN' -and $modNames[$i].($field.Name) -cne $field.Value) {
                throw "Client item localization changed outside zhCN: $i / $($field.Name)"
            }
        }
    }
}
if ($sourceBuild) { Write-Host 'Verified 37 CN originals and official localization updates.' }
Write-Host 'Verification passed: CN 95039, 188 FarmHub files, 11 route targets, four Wild Temple layouts, rune audio, visibility, stash, warcries, hydra and item tiers.'
