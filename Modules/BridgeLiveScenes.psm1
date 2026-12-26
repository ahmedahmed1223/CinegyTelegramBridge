#requires -Version 7
Set-StrictMode -Version Latest

function Get-BridgeLiveSceneValue {
    param($Object, [Parameter(Mandatory)][string]$Name)
    if ($null -eq $Object) { return $null }
    if ($Object -is [System.Collections.IDictionary]) {
        if ($Object.Contains($Name)) { return $Object[$Name] }
        return $null
    }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -ne $property) { return $property.Value }
    return $null
}

function Get-BridgeLegacySceneId {
    param(
        [Parameter(Mandatory)][int]$Layer,
        [Parameter(Mandatory)]$Record
    )
    $material = @(
        $Layer
        [string](Get-BridgeLiveSceneValue -Object $Record -Name 'Key')
        [string](Get-BridgeLiveSceneValue -Object $Record -Name 'ActiveId')
        [string](Get-BridgeLiveSceneValue -Object $Record -Name 'At')
    ) -join '|'
    $bytes = [Text.Encoding]::UTF8.GetBytes($material)
    $hash = [Security.Cryptography.SHA256]::HashData($bytes)
    return "legacy-$(([Convert]::ToHexString($hash)).Substring(0, 16).ToLowerInvariant())"
}

function ConvertTo-BridgePublicScreenText {
    # The only persisted copy is the short, already public confirmation line.
    # Never promote Variables, AirCopy or an arbitrary object to public text.
    param([AllowNull()]$Value)
    if ($Value -isnot [string]) { return '' }
    $line = ($Value -replace '[\p{Cc}\u2028\u2029]+', ' ').Trim()
    if ($line.Length -le 200) { return $line }
    $stop = if ([char]::IsHighSurrogate($line[199])) { 199 } else { 200 }
    return $line.Substring(0, $stop) + '…'
}

function New-BridgeLiveSceneRecord {
    param(
        [Parameter(Mandatory)]$Record,
        [AllowNull()][int]$LegacyLayer,
        [switch]$Legacy
    )
    $layerValue = if ($Legacy) { $LegacyLayer } else { Get-BridgeLiveSceneValue -Object $Record -Name 'Layer' }
    $layer = 0
    if (-not [int]::TryParse([string]$layerValue, [ref]$layer) -or $layer -lt 0) {
        throw 'scene layer must be a non-negative integer'
    }
    $sceneId = [string](Get-BridgeLiveSceneValue -Object $Record -Name 'SceneId')
    if ($Legacy) { $sceneId = Get-BridgeLegacySceneId -Layer $layer -Record $Record }
    if ([string]::IsNullOrWhiteSpace($sceneId)) { throw 'scene identity is required' }

    $at = Get-BridgeLiveSceneValue -Object $Record -Name 'At'
    $scene = [pscustomobject]@{
        SceneId  = $sceneId.Trim()
        Layer    = $layer
        Key      = [string](Get-BridgeLiveSceneValue -Object $Record -Name 'Key')
        At       = if ($null -eq $at) { '' } else { [string]$at }
        UserId   = [long](Get-BridgeLiveSceneValue -Object $Record -Name 'UserId')
        ChatId   = [long](Get-BridgeLiveSceneValue -Object $Record -Name 'ChatId')
        ActiveId = [string](Get-BridgeLiveSceneValue -Object $Record -Name 'ActiveId')
        ActiveIdConfirmed = [bool](Get-BridgeLiveSceneValue -Object $Record -Name 'ActiveIdConfirmed')
        Source   = if ([string]::IsNullOrWhiteSpace([string](Get-BridgeLiveSceneValue -Object $Record -Name 'Source'))) { 'bridge' } else { [string](Get-BridgeLiveSceneValue -Object $Record -Name 'Source') }
        TemplatePath = [string](Get-BridgeLiveSceneValue -Object $Record -Name 'TemplatePath')
        LastVerifiedAtUtc = [string](Get-BridgeLiveSceneValue -Object $Record -Name 'LastVerifiedAtUtc')
    }
    $label = [string](Get-BridgeLiveSceneValue -Object $Record -Name 'MadarShowName')
    if ($scene.UserId -gt 0 -and $label -and $label.Length -le 100) {
        $scene | Add-Member -NotePropertyName MadarShowName -NotePropertyValue $label
    }
    if (-not $Legacy -and $scene.Source -eq 'bridge') {
        $line = ConvertTo-BridgePublicScreenText (Get-BridgeLiveSceneValue -Object $Record -Name 'text')
        if ($line) { $scene | Add-Member -NotePropertyName text -NotePropertyValue $line }
    }
    return $scene
}

function ConvertTo-BridgeLiveSceneState {
    [OutputType([pscustomobject])]
    param([AllowNull()]$Document)

    try {
        $payload = Get-BridgeLiveSceneValue -Object $Document -Name 'Data'
        if ($null -eq $payload) { $payload = $Document }
        $canonicalScenes = Get-BridgeLiveSceneValue -Object $payload -Name 'Scenes'
        $scenes = [System.Collections.Generic.List[object]]::new()
        $identities = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

        if ($null -ne $canonicalScenes) {
            foreach ($record in @($canonicalScenes)) {
                $scene = New-BridgeLiveSceneRecord -Record $record
                if (-not $identities.Add($scene.SceneId)) { throw "duplicate scene identity '$($scene.SceneId)'" }
                $scenes.Add($scene)
            }
        }
        elseif ($null -ne $payload) {
            if ($payload -is [System.Collections.IDictionary]) {
                $entries = @($payload.GetEnumerator() | ForEach-Object { [pscustomobject]@{ Name = [string]$_.Key; Value = $_.Value } })
            }
            else {
                $entries = @($payload.PSObject.Properties)
            }
            foreach ($entry in $entries) {
                $layer = 0
                if (-not [int]::TryParse([string]$entry.Name, [ref]$layer)) { continue }
                $scene = New-BridgeLiveSceneRecord -Record $entry.Value -LegacyLayer $layer -Legacy
                if (-not $identities.Add($scene.SceneId)) { throw "duplicate scene identity '$($scene.SceneId)'" }
                $scenes.Add($scene)
            }
        }

        return [pscustomobject]@{
            Success = $true
            SchemaVersion = 1
            Scenes = @($scenes)
            Error = ''
        }
    }
    catch {
        return [pscustomobject]@{
            Success = $false
            SchemaVersion = 1
            Scenes = @()
            Error = $_.Exception.Message
        }
    }
}

function Get-BridgeLiveScenesForLayer {
    param(
        [Parameter(Mandatory)]$State,
        [Parameter(Mandatory)][int]$Layer
    )
    # The catalog can hold many unrelated layers. Loop over records directly
    # so each lookup avoids a pipeline callback for every scene.
    foreach ($scene in (Get-BridgeLiveSceneValue -Object $State -Name 'Scenes')) {
        if ([int]$scene.Layer -eq $Layer) { $scene }
    }
}

function Get-BridgeLiveScenes {
    param([Parameter(Mandatory)]$State)
    return @(Get-BridgeLiveSceneValue -Object $State -Name 'Scenes')
}

function Test-BridgeSceneMode {
    param(
        [ValidateSet('Single', 'Multi')][string]$RequestedMode = 'Single',
        [Parameter(Mandatory)]$Capabilities
    )
    $verified = [bool](Get-BridgeLiveSceneValue -Object $Capabilities -Name 'Verified')
    if ($RequestedMode -eq 'Multi' -and $verified) {
        return [pscustomobject]@{ Mode = 'Multi'; Verified = $true; Error = '' }
    }
    $modeError = if ($RequestedMode -eq 'Multi') {
        $detail = [string](Get-BridgeLiveSceneValue -Object $Capabilities -Name 'Error')
        if ([string]::IsNullOrWhiteSpace($detail)) { 'وضع المشاهد المتعددة غير متاح حتى يثبت Cinegy هوية العنصر النشط والتحكم بالطبقة.' } else { "وضع المشاهد المتعددة غير متاح: $detail" }
    }
    else { '' }
    return [pscustomobject]@{ Mode = 'Single'; Verified = $verified; Error = $modeError }
}

Export-ModuleMember -Function ConvertTo-BridgeLiveSceneState, Get-BridgeLiveScenes, Get-BridgeLiveScenesForLayer, Test-BridgeSceneMode, ConvertTo-BridgePublicScreenText
