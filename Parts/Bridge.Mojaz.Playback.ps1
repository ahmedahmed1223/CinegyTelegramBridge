#requires -Version 7
<#
    Dot-sourced by TelegramBridge.ps1. NOT a module: these functions must
    share the bridge script's scope and $script: state.

    The run on air: starting it, walking the table, the urgent handling that
    interrupts it, and the state that survives a restart mid-bulletin.

    Split out of Bridge.Mojaz.ps1, which had grown to 2733 lines - three times
    the size this repository asks a file to stay under, and past the point
    where the file's own table of contents fits on a screen. Nothing moved
    between scopes: dot-sourced parts share one, so this is the same text in
    four places instead of one.
#>

# ------------------------------------------------------------------ playback

function Get-MojazResolvedRunSnapshot {
    param([Parameter(Mandatory)]$Bulletin, $Schedule)
    # Resolve frames on a copy so rendering the plan and starting it share
    # the same input without changing the saved editorial revision.
    $resolved = $Bulletin | ConvertTo-Json -Depth 12 | ConvertFrom-Json
    Set-JsonProp $resolved 'DelaySeconds' (Get-MojazDelaySeconds -Bulletin $Bulletin)
    Set-JsonProp $resolved 'IntroExtraSeconds' (Get-MojazIntroSeconds -Bulletin $Bulletin)
    Set-JsonProp $resolved 'LastRowSeconds' (Get-MojazLastRowSeconds -Bulletin $Bulletin)
    return New-MojazRunSnapshot -Bulletin $resolved -SceneTiming (Get-MojazBulletinSceneTiming -Bulletin $Bulletin) -Schedule $Schedule `
        -OffsetSeconds ((Get-SettingInt 'MojazSyncOffsetMs' 400) / 1000.0)
}

function Get-MojazRunRowVariables {
    param($Row, $Playback)
    $templateImage = [string](Get-JsonProp $Playback 'TemplateImage')
    $fields = @(Get-JsonProp $Playback 'DesignFields' | Where-Object { $_ })
    if (-not $fields.Count) { return Get-MojazRowVariables -Row $Row -TemplateImage $templateImage }
    $values = @{}
    foreach ($field in $fields) {
        $name = [string](Get-JsonProp $field 'Name')
        $kind = [string](Get-JsonProp $field 'Kind')
        if ($name -eq $script:MojazImageVariable -and $kind -eq 'media') {
            $image = (Get-MojazRowVariables -Row $Row -TemplateImage $templateImage)[$name]
            if ($image) { $values[$name] = $image }
        }
        else {
            $value = Get-MojazRowFieldValue -Row $Row -FieldName $name -Kind $kind
            if ($kind -eq 'text' -or $value) { $values[$name] = $value }
        }
    }
    return $values
}

function Test-MojazAlternateFieldIsolation {
    param([int]$Layer, [object[]]$Fields)
    if (-not $Fields) { return $true }
    $names = @($Fields | ForEach-Object { [string](Get-JsonProp $_ 'Name') })
    $store = Get-TemplateStore
    $layers = @(@(Get-KnownLayers) + @($script:OnAir.Keys) | Sort-Object -Unique)
    foreach ($otherLayer in $layers) {
        if ([int]$otherLayer -eq $Layer) { continue }
        $observed = Read-MojazLayerStamp -Layer ([int]$otherLayer)
        if ($observed -ceq 'empty') { continue }

        # The postbox is channel-wide. An active layer can be exempt only
        # when the live item and the scene file still match our own SHOW.
        $shown = $script:LastSuccessfulLayerShows[[int]$otherLayer]
        if (-not $observed -or $observed -cne (Get-MojazRunSceneStamp -Playback $shown)) { return $false }
        $otherKey = [string](Get-JsonProp $shown 'Key')
        if (-not $otherKey) { return $false }
        $otherPath = [string](Get-JsonProp (Get-JsonProp $store.Map $otherKey) 'Path')
        $expectedWrite = [long](Get-JsonProp $shown 'SceneWriteTicks')
        if (-not $otherPath -or -not $expectedWrite -or $otherPath -cne [string](Get-JsonProp $shown 'TemplatePath')) { return $false }
        $sceneFile = Get-Item -LiteralPath $otherPath -ErrorAction SilentlyContinue
        if (-not $sceneFile -or $sceneFile.LastWriteTimeUtc.Ticks -ne $expectedWrite) { return $false }
        if (Get-MojazDesignFields -TemplateKey $otherKey | Where-Object { $_.Consumed -and $_.Name -in $names }) { return $false }
    }
    return $true
}

function Start-MojazPlayback {
    <#
        Shows the first row, then leaves the rest to the tick.

        The run works from a snapshot taken here and never reads the saved
        bulletin again, so editing or even deleting the table mid-bulletin
        changes what plays next time, not what is on air now.

        The show goes through the ordinary pipeline so this screen cannot skip
        maintenance mode, the layer policy, the live Cinegy check or the audit
        trail - a bulletin is still a graphic going on air.
    #>
    param([Parameter(Mandatory)][long]$ChatId, [long]$UserId = 0, [string]$ScheduleId = '', [switch]$Force, $Bulletin,
        [hashtable]$ReviewedPlan, [string]$ScheduledOperatorName = '')
    if ($UserId -eq 0) { $UserId = $ChatId }
    if ($script:MojazPlayback) {
        Send-TelegramMessage -ChatId $ChatId -Text (T 'mjp.alreadyRunning')
        return $false
    }
    $explicitBulletin = $PSBoundParameters.ContainsKey('Bulletin')
    if (-not $explicitBulletin) { $bulletin = Get-MojazSelected -ChatId $ChatId }
    if (-not $bulletin) {
        Send-TelegramMessage -ChatId $ChatId -Text (T 'mjp.notThere')
        return $false
    }
    if (-not (Test-MojazBulletinPlaybackDesign -Bulletin $bulletin)) {
        Send-TelegramMessage -ChatId $ChatId -Text (T 'mjp.designPlaybackUnavailable')
        return $false
    }
    # The urgent outranks the bulletin, so starting one underneath it is a
    # decision the operator makes rather than one this screen makes for them.
    # A scheduled start never reaches here while the urgent is up: the queue
    # holds it, and passes -Force once the air is clear.
    if (-not $Force -and (Test-MojazUrgentOnAir)) {
        Send-TelegramMessage -ChatId $ChatId `
            -Text (T 'mjp.urgentOnAirWhen' $([string]$bulletin.Name)) `
            -ReplyMarkup (Get-MojazUrgentWaitKeyboard)
        return $false
    }
    $schedule = if ($ScheduleId) { [pscustomobject]@{ Id = $ScheduleId } } else { $null }
    $snapshot = if ($ReviewedPlan) { $ReviewedPlan.Snapshot } else { (Get-MojazResolvedRunSnapshot -Bulletin $bulletin -Schedule $schedule).Value }
    if (-not $snapshot) {
        Send-TelegramMessage -ChatId $ChatId -Text (T 'mjp.boardEmpty') -ReplyMarkup (Get-MojazKeyboard -Bulletin $bulletin)
        return $false
    }
    $rows = @($snapshot.Rows)
    $designKey = Get-MojazBulletinDesignKey -Bulletin $bulletin
    $alternate = $designKey -ne $script:MojazTemplateKey
    $template = Get-MojazPlaybackTemplate -Bulletin $bulletin
    $layer = [int](Get-JsonProp $template 'Layer')
    $scenePath = [string](Get-JsonProp $template 'Path')
    if ($alternate -and ($layer -le 0 -or -not $scenePath)) { return $false }
    $fields = @(if ($alternate) {
            if ($ReviewedPlan) { Get-JsonProp $ReviewedPlan 'DesignFields' }
            else { Get-MojazRowFieldPrompts -TemplateKey $designKey }
        })
    if ($alternate -and -not $fields.Count) { return $false }
    if ($alternate -and -not (Test-MojazAlternateFieldIsolation -Layer $layer -Fields $fields)) { return $false }
    $types = Get-TemplateFieldTypeOverrides -Template $template
    foreach ($field in $fields) {
        if ($field.Kind -eq 'media' -and -not $types.ContainsKey($field.Name)) { $types[$field.Name] = 'File' }
    }
    # The template's picture is part of the snapshot too: a row set to
    # "template" must show the picture the scene had when the run started,
    # not one edited into it half way through.
    $templateImage = if ($ReviewedPlan) { $ReviewedPlan.TemplateImage }
        elseif ($alternate) { Get-MojazTemplateImage -Path $scenePath }
        else { Get-MojazTemplateImage }
    $reviewedTarget = @{}
    $guardedLayer = 0
    $ticker = $null
    if ($ReviewedPlan) {
        $guardedLayer = [int]$ReviewedPlan.Layer
        $ticker = $ReviewedPlan.Ticker
        $reviewedTarget = @{ ExpectedLayerStamp = $ReviewedPlan.LayerStamp; ExpectedLayer = $ReviewedPlan.Layer
            ExpectedTemplatePath = $ReviewedPlan.ScenePath; RequireEventIdentity = $true }
    }
    elseif ($alternate) {
        $guardedLayer = $layer
        $ticker = Get-MojazTickerReview
        # Without an operator confirming a replacement, an alternate
        # appointment may use only an independently verified empty layer.
        $reviewedTarget = @{ ExpectedLayerStamp = 'empty'; ExpectedLayer = $layer
            ExpectedTemplatePath = $scenePath; RequireEventIdentity = $true }
    }
    if ($alternate) {
        $reviewedTarget.VariableTypes = $types
        # The layer-specific SHOW already carries the first row. Only the
        # guarded bulletin tick may send subsequent channel-wide writes.
        $reviewedTarget.SkipPostboxWrites = $true
    }
    if ((Get-JsonProp $ticker 'Layer') -eq $guardedLayer) { $ticker = $null }
    if ($ScheduleId -and $ScheduledOperatorName) { $reviewedTarget.ScheduledOperatorName = $ScheduledOperatorName }
    $runDesign = @{ DesignFields = $fields; TemplateImage = $templateImage }
    $result = Invoke-ShowTemplateResult -Key $designKey -Variables (Get-MojazRunRowVariables -Row $rows[0] -Playback $runDesign) `
        -ChatId $ChatId -UserId $UserId @reviewedTarget
    if (-not $result -or -not $result.Success) {
        $reason = if ($result) { [string](Get-JsonProp $result 'Error') } else { (T 'mjp.showFailed') }
        Send-TelegramMessage -ChatId $ChatId -Text (T 'mjp.didNotStart' $reason) -ReplyMarkup (Get-MojazKeyboard -Bulletin $bulletin)
        return $false
    }
    # Asked once, before the state is built: it is an HTTP round trip on the
    # path a bulletin takes to air, and asking twice would double both the
    # delay and the chance of it failing. $template is not in scope inside the
    # table below, which is why this is resolved out here and named.
    $airStartedAt = if (Get-Setting 'MojazAnchorToAirClock') { Get-CinegyLayerStartedAtUtc -Layer $layer } else { $null }
    $airOffset = Get-MojazAirClockOffset -StartedAtUtc $airStartedAt
    # Refused by the rule above means refused here too: an anchor not good
    # enough to time this run is not good enough to resume it either.
    if ($airOffset -le 0) { $airStartedAt = $null }
    # Said out loud, once per run. A feature whose whole claim is millisecond
    # accuracy has to report what it actually did: without this the log shows
    # a refusal but never an acceptance, so "the anchor was used" and "the
    # engine said nothing and we fell back" look identical from the outside.
    if ($airStartedAt) {
        Write-BridgeLog "Bulletin timed from Cinegy's own start: offset $([math]::Round($airOffset * 1000))ms (the SHOW round trip), fade window $([math]::Round((Get-MojazSceneFrames -Which intro -Bulletin $bulletin) / (Get-MojazFps -Bulletin $bulletin) * 1000))ms."
    }
    elseif (Get-Setting 'MojazAnchorToAirClock') {
        Write-BridgeLog "Bulletin timed from the bridge's own clock: Cinegy gave no usable start moment for this SHOW." 'WARN'
    }
    $script:MojazPlayback = @{
        Index = 0; ChatId = $ChatId; UserId = $UserId
        # Monotonic, and started the moment the scene is actually up: every
        # row's moment is measured from here, so a slow send delays that row
        # and no other. ClockOffset exists so a test can move time.
        Clock = [System.Diagnostics.Stopwatch]::StartNew()
        # Anchored to the engine's own start moment when it gave one, so the
        # SHOW's round trip is not counted as part of the scene.
        ClockOffset = $airOffset
        AirStartedAt = $(if ($airStartedAt) { $airStartedAt.ToString('o') } else { '' })
        Rows = $rows
        Plan = @($snapshot.Plan)
        ExitAtSeconds = [double]$snapshot.ExitAtSeconds
        SyncToLoop = [bool]$snapshot.SyncToLoop
        BulletinId = [string]$snapshot.BulletinId
        BulletinName = [string]$snapshot.BulletinName
        # Wall clock, not the stopwatch: after a restart the stopwatch is gone
        # and this is the only thing that says how far in the run had got.
        StartedAt = (Get-Date).ToString('o')
        BulletinRevision = [int]$snapshot.BulletinRevision
        ScheduleId = $ScheduleId
        MadarOperatorName = $(if ($ScheduleId) { $ScheduledOperatorName } else { Get-WebIntegrationOperatorName -Actor $UserId })
        TemplateImage = $templateImage
        ActiveId = [string](Get-JsonProp $result 'ActiveId')
        ActiveIdConfirmed = [bool](Get-JsonProp $result 'ActiveIdConfirmed')
        ReviewedLayer = $guardedLayer
        DesignKey = $designKey
        DesignFields = $fields
        VariableTypes = $(if ($alternate) { $types } else { @{} })
        OutroSeconds = $(if ($alternate) {
                if ($ReviewedPlan) { [double]$ReviewedPlan.OutroSeconds }
                else { [double](Get-JsonProp (Get-MojazBulletinSceneTiming -Bulletin $bulletin) 'OutroSeconds') }
            })
    }
    # Now that the bulletin is really on air, the strip stands down: they
    # share the bottom of the screen, and it returns when this ends.
    if ($guardedLayer) {
        if (-not (Get-MojazRunSceneStamp -Playback $script:MojazPlayback)) {
            $script:MojazPlayback.StopFailed = $true
            $script:MojazPlayback.Clock.Stop()
        }
        elseif ($ticker) { Hide-MojazTicker -ChatId $ChatId -UserId $UserId -ReviewedTicker $ticker | Out-Null }
    }
    else { Hide-MojazTicker -ChatId $ChatId -UserId $UserId | Out-Null }
    # The permanent trail. A bulletin reached air as a plain air_control SHOW
    # of the Mojaz scene, which says a graphic went up and nothing about which
    # bulletin it was, how many stories it carried, or whether a person or a
    # schedule started it - so a report had nothing to report.
    $script:MojazPlayback.OperationId = "mojaz-$([guid]::NewGuid().ToString('N'))"
    Write-AuditRecord -OperationId ([string]$script:MojazPlayback.OperationId) -EventName mojaz_run -Result started `
        -UserId $UserId -UserName (Get-UserDisplayName -UserId $UserId) -ChatId $ChatId -Action START `
        -Layer $layer -Target ([string]$snapshot.BulletinName) -Count ($rows.Count) `
        -Values $(if ([string]$snapshot.ScheduleId) { 'scheduled' } else { 'manual' })
    Save-MojazPlaybackState | Out-Null
    Write-BridgeLog "Mojaz playback started by $UserId ($($rows.Count) rows, $(Get-MojazDelayFrames -Bulletin $bulletin) frames each)"
    # On the record too: "every headline played twice" is a question asked
    # after the bulletin, when the screen that warned is long gone.
    $fitNote = Get-MojazBulletinLoopFitNote -Bulletin $bulletin
    if ($fitNote) { Write-BridgeLog "Mojaz row hold does not fit the scene loop: $fitNote" 'WARN' }
    Add-AuditEntry (T 'mjp.started' $([string]$snapshot.BulletinName) $($rows.Count) $(Format-UserAuditActor -UserId $UserId))
    if (-not $explicitBulletin) { Show-MojazScreen -ChatId $ChatId -UserId $UserId }
    return $true
}

function Write-MojazRunEnd {
    <#
        Closes the run that Start-MojazPlayback opened, so a report can say how
        long a bulletin actually held the screen and not merely that it began.

        Called from BOTH endings - the bulletin's own stop, and the layer being
        taken by something else - because a run closed in only one of them
        would sit in the report reading "still on air" for ever.
    #>
    param([Parameter(Mandatory)]$Playback, [long]$UserId = 0, [long]$ChatId = 0)
    $user = if ($UserId -gt 0) { $UserId } else { [long](Get-JsonProp $Playback 'UserId') }
    $chat = if ($ChatId -gt 0) { $ChatId } else { [long](Get-JsonProp $Playback 'ChatId') }
    # The playback's own monotonic clock, which is the number the newsroom asks
    # about: the two audit stamps would also count a slow write between them.
    $clock = Get-JsonProp $Playback 'Clock'
    $ranMs = if ($clock) { [long]([double]$clock.Elapsed.TotalMilliseconds + [double](Get-JsonProp $Playback 'ClockOffset') * 1000) } else { 0 }
    Write-AuditRecord -OperationId ([string](Get-JsonProp $Playback 'OperationId')) -EventName mojaz_run -Result completed `
        -UserId $user -UserName (Get-UserDisplayName -UserId $user) -ChatId $chat -Action END `
        -Target ([string](Get-JsonProp $Playback 'BulletinName')) -Count (@(Get-JsonProp $Playback 'Rows').Count) `
        -DurationMs $ranMs -Values $(if ([string](Get-JsonProp $Playback 'ScheduleId')) { 'scheduled' } else { 'manual' })
}

function Set-MojazPlaybackStopFailed {
    <#
        Freezes a bulletin whose exit could not be confirmed, and keeps it
        stoppable.

        The same shape as Set-UrgentRunStopFailed, and for the same reason: a
        false answer, a thrown one, and a vanished template all leave the
        scene's state unknown, so the engine may not write again - but erasing
        the run would strand the bulletin on air with no engine and no retry.

        This is what the code used to do. Invoke-ExitLayer's result went to
        Out-Null and the state file was deleted BEFORE the attempt, so an
        unreachable Cinegy left the scene looping its last headline for ever,
        unrecoverable even by restarting the bridge, while the schedule record
        said `completed` and the operator was told it had left air. One second
        later the news strip came back on top of it - the overlap the whole
        stand-down exists to prevent.
    #>
    param([Parameter(Mandatory)]$Playback, [long]$ChatId = 0, [switch]$FieldsBlocked)
    $Playback.StopFailed = $true
    $Playback.FieldsBlocked = [bool]$FieldsBlocked
    if ($Playback.Clock) { $Playback.Clock.Stop() }
    $script:MojazPlayback = $Playback
    Save-MojazPlaybackState | Out-Null
    if ($FieldsBlocked) { Write-BridgeLog 'Bulletin field isolation could not be confirmed; no further row updates will be sent.' 'WARN' }
    else { Write-BridgeLog "Bulletin exit could not be confirmed; the run is frozen and still stoppable." 'WARN' }
    if ($ChatId -gt 0) {
        Send-TelegramMessage -ChatId $ChatId -Text (T 'mjp.exitUnconfirmed')
    }
    return $false
}

function Stop-MojazPlayback {
    <# Ends the bulletin the way it ends itself: EXIT, so the scene plays its
       outro instead of being cut.

       Returns $false without settling the run when the exit is not confirmed -
       see Set-MojazPlaybackStopFailed. Callers that announce an ending must
       check the answer before announcing it. #>
    param([long]$ChatId = 0, [long]$UserId = 0, [switch]$Quiet, [string]$ExpectedLayerStamp = '')
    if (-not $script:MojazPlayback) { return $false }
    $playback = $script:MojazPlayback
    $layer = Get-MojazRunLayer -Playback $playback
    if ($ExpectedLayerStamp -and $layer -le 0) { return $false }
    if ((Get-JsonProp $playback 'ReviewedLayer') -and -not $ExpectedLayerStamp) {
        $ExpectedLayerStamp = Confirm-MojazReviewedRunScene -Playback $playback
        if (-not $ExpectedLayerStamp) { return $false }
    }
    # Detach only in memory, so the exit below cannot recurse back into here
    # through Stop-MojazForLayer. The durable snapshot stays on disk until the
    # exit has actually succeeded, which is what makes recovery possible.
    $script:MojazPlayback = $null
    if ($layer -gt 0) {
        $chat = if ($ChatId -gt 0) { $ChatId } else { [long]$playback.ChatId }
        $user = if ($UserId -gt 0) { $UserId } else { [long]$playback.UserId }
        $exited = $false
        try {
            # -System: bulletin teardown, not an operator asking to leave.
            # Only a tick or recovery without an explicit actor ends on behalf of this run.
            $automatic = @{}
            if (-not $UserId -and -not $ChatId -and (Get-JsonProp $playback 'MadarOperatorName')) {
                $automatic.AutomaticOperatorName = [string]$playback.MadarOperatorName
                $automatic.AutomaticRole = if ($playback.ScheduleId) { 'scheduled' } else { 'started' }
            }
            $exited = Invoke-ExitLayer -Layer $layer -ChatId $chat -UserId $user -System -ExpectedLayerStamp $ExpectedLayerStamp @automatic
        }
        catch {
            Write-BridgeLog "Bulletin exit attempt failed: $($_.Exception.Message)" 'WARN'
        }
        if (-not $exited) { return (Set-MojazPlaybackStopFailed -Playback $playback -ChatId $chat) }
    }
    Clear-MojazPlaybackState
    Write-MojazRunEnd -Playback $playback -UserId $UserId -ChatId $ChatId
    if ([string]$playback.ScheduleId) {
        Set-MojazScheduleStatus -ScheduleId ([string]$playback.ScheduleId) -Status 'completed' -Fields @{ CompletedAt = [datetimeoffset]::Now.ToString('o') } | Out-Null
    }
    # The bulletin is off, so the strip may come back - after the outro.
    Request-MojazTickerReturn -Playback $playback | Out-Null
    if (-not $Quiet -and $ChatId -gt 0) { Show-MojazScreen -ChatId $ChatId -UserId $UserId }
    # An urgent that agreed to wait for this bulletin goes out now.
    Update-MojazPendingUrgent | Out-Null
    return $true
}

function Get-MojazRunLayer {
    param($Playback)
    $reviewedLayer = [int](Get-JsonProp $Playback 'ReviewedLayer')
    if ($reviewedLayer -gt 0) { return $reviewedLayer }
    return [int](Get-JsonProp (Get-MojazTemplate) 'Layer')
}

function Get-MojazRunDesignKey {
    param($Playback)
    $key = [string](Get-JsonProp $Playback 'DesignKey')
    if ($key) { return $key }
    return [string]$script:MojazTemplateKey
}

function Get-MojazRunSceneStamp {
    param($Playback)
    return Get-CinegyLayerReviewStamp -Status @{
        Success = (Get-JsonProp $Playback 'ActiveIdConfirmed'); IsOnAir = $true; ActiveId = (Get-JsonProp $Playback 'ActiveId')
    }
}

function Read-MojazLayerStamp {
    param([int]$Layer)
    $live = Get-TitlerLayerStatus -AirServerAddress $config.AirServerAddress -AirChannelNumber $config.AirChannelNumber `
        -Layer $Layer -TimeoutSec (Get-SettingInt 'CinegyMonitorTimeoutSeconds' 1)
    return Get-CinegyLayerReviewStamp -Status $live
}

function Confirm-MojazReviewedRunScene {
    param($Playback)
    $layer = [int](Get-JsonProp $Playback 'ReviewedLayer')
    $expected = Get-MojazRunSceneStamp -Playback $Playback
    $observed = if ($expected) { Read-MojazLayerStamp -Layer $layer }
    if ($expected -and $expected -ceq $observed) { return $expected }
    if ($observed) {
        # The replacement is known. Close our run without even scheduling a
        # ticker SHOW, which could replace another graphic on its own layer.
        Stop-MojazForLayer -Layer $layer -SkipTickerReturn | Out-Null
    }
    else { Set-MojazPlaybackStopFailed -Playback $Playback | Out-Null }
    return ''
}

function Get-CinegyLayerStartedAtUtc {
    <#
        When the engine says the item on this layer actually went on air.

        The active item carries ScheduledAt to the millisecond, in the
        engine's own reckoning, and it does not move while the scene loops - a
        logo shown three days ago still reports the moment it started. That
        makes it the one true zero for anything timed against the scene.

        The bridge's own clock starts when the SHOW request returns, which is
        a round trip later and jittered by whatever the poll loop was doing.
        Inside a fade of 1.2 seconds that has been good enough; it is still
        the wrong zero, and it is unavailable altogether to a bridge that has
        just restarted.

        Returns $null when the engine will not say - a blocked endpoint, a
        layer that is not up - and $null means "use the local clock", which is
        what every run did before this.
    #>
    param([Parameter(Mandatory)][int]$Layer, [int]$TimeoutSec = 0)
    if ($TimeoutSec -le 0) { $TimeoutSec = Get-AirTimeout }
    try {
        $status = Get-TitlerLayerStatus -AirServerAddress $config.AirServerAddress `
            -AirChannelNumber $config.AirChannelNumber -Layer $Layer -TimeoutSec $TimeoutSec
    }
    catch { return $null }
    return Get-CinegyStatusStartedAtUtc -Status $status
}

function Get-CinegyStatusStartedAtUtc {
    param($Status)
    if (-not $Status -or -not [bool](Get-JsonProp $Status 'Success')) { return $null }
    $xml = [string](Get-JsonProp $Status 'ActiveXml')
    if ([string]::IsNullOrWhiteSpace($xml)) { return $null }
    $match = [regex]::Match($xml, 'ScheduledAt\s*=\s*"([^"]+)"')
    if (-not $match.Success) { return $null }
    $at = [datetime]::MinValue
    # RoundtripKind so the trailing Z is honoured rather than read as local
    # time, which would put the anchor hours out.
    if (-not [datetime]::TryParse($match.Groups[1].Value, [System.Globalization.CultureInfo]::InvariantCulture,
            [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$at)) { return $null }
    return $at.ToUniversalTime()
}

function Get-CinegyStatusStartTicks {
    param($Status)
    $startedAt = Get-CinegyStatusStartedAtUtc -Status $Status
    if ($startedAt) { return $startedAt.Ticks }
    return [long]0
}

function Get-MojazAirClockOffset {
    <#
        How far into the scene the engine says we already are, used as the
        run's starting offset so every moment afterwards is measured from the
        engine's zero rather than the bridge's.

        Takes the moment rather than reading it, so the rule lives in one
        place and the caller pays for exactly one round trip.

        Refused when it is not believable: a negative offset means the two
        clocks disagree about the present, and a large one means the item on
        that layer is not the one just shown. Either way the local clock is
        used, because a wrong anchor moves every write out of the fade, which
        is worse than the small error it was meant to remove.
    #>
    param([AllowNull()]$StartedAtUtc, [double]$MaximumSeconds = 10.0, [datetime]$Now = [datetime]::UtcNow)
    if (-not $StartedAtUtc) { return 0.0 }
    $offset = ($Now - ([datetime]$StartedAtUtc).ToUniversalTime()).TotalSeconds
    if ($offset -lt 0 -or $offset -gt $MaximumSeconds) {
        Write-BridgeLog "Ignoring the engine's start time - it is $([math]::Round($offset, 2))s away, which is not this SHOW." 'WARN'
        return 0.0
    }
    return $offset
}

function Get-MojazElapsedSeconds {
    <# How long this run has been going, by a clock that cannot step. #>
    if (-not $script:MojazPlayback) { return 0.0 }
    return ([double]$script:MojazPlayback.Clock.Elapsed.TotalSeconds + [double]$script:MojazPlayback.ClockOffset)
}

function Get-MojazUrgentTemplate {
    <# The template that outranks the bulletin. Named here for the same reason
       the bulletin's own key is: this is that newsroom's arrangement, and a
       rename in the registry is a change here. #>
    $store = Get-TemplateStore
    if (-not $store.Map.ContainsKey($script:MojazUrgentKey)) { return $null }
    return $store.Map[$script:MojazUrgentKey]
}

function Test-MojazUrgentOnAir {
    $template = Get-MojazUrgentTemplate
    if (-not $template) { return $false }
    return $script:OnAir.ContainsKey([int]$template.Layer)
}

function Get-MojazTickerTemplate {
    <# The news strip, which shares the bulletin's segment. #>
    $store = Get-TemplateStore
    if (-not $store.Map.ContainsKey($script:MojazTickerKey)) { return $null }
    return $store.Map[$script:MojazTickerKey]
}

function Hide-MojazTicker {
    <#
        The bulletin and the strip share the bottom of the screen, so the strip
        stands down while a bulletin is on air and comes back after it.

        Taken off by EXIT rather than a cut, so it leaves the way it was drawn
        to leave. Only a strip that was actually up is remembered for return:
        putting one on air that nobody had asked for would be this screen
        deciding what the channel looks like.
    #>
    param([long]$ChatId = 0, [long]$UserId = 0, [hashtable]$ReviewedTicker)
    $script:MojazTickerReturn = $null
    if (-not (Get-Setting 'MojazHidesTicker')) { return $false }
    $template = Get-MojazTickerTemplate
    if (-not $template) { return $false }
    $layer = [int]$template.Layer
    $onAir = $script:OnAir[$layer]
    if ([string](Get-JsonProp $onAir 'Key') -ne $script:MojazTickerKey) { return $false }
    if ($ReviewedTicker -and $layer -ne $ReviewedTicker.Layer) { return $false }
    $chat = if ($ChatId -gt 0) { $ChatId } else { [long](Get-JsonProp $script:OnAir[$layer] 'ChatId') }
    if ($chat -le 0) { return $false }
    Write-BridgeLog "Mojaz starting: standing the news strip down from layer $layer."
    # -System: standing the strip down to make room for the bulletin is the
    # bulletin engine's own move, not a hide the operator asked for.
    $stamp = [string](Get-JsonProp $ReviewedTicker 'Stamp')
    # This is an automatic side effect of this specific bulletin, not a direct ticker command.
    $automatic = @{}
    if ($script:MojazPlayback -and $script:MojazPlayback.UserId -eq $UserId -and (Get-JsonProp $script:MojazPlayback 'MadarOperatorName')) {
        $automatic.AutomaticOperatorName = $script:MojazPlayback.MadarOperatorName
        $automatic.AutomaticRole = if ($script:MojazPlayback.ScheduleId) { 'bulletinSchedule' } else { 'bulletinStart' }
    }
    if (-not (Invoke-ExitLayer -Layer $layer -ChatId $chat -UserId $UserId -System -ExpectedLayerStamp $stamp @automatic)) { return $false }
    $script:MojazTickerReturn = @{ At = $null; ChatId = $chat; UserId = $UserId
        MadarOperatorName = [string](Get-JsonProp $automatic 'AutomaticOperatorName'); MadarRole = [string](Get-JsonProp $automatic 'AutomaticRole')
        ReviewedLayer = [int](Get-JsonProp $ReviewedTicker 'Layer'); ReviewedStamp = $stamp }
    return $true
}

function Get-MojazTickerReview {
    if (-not (Get-Setting 'MojazHidesTicker')) { return }
    $layer = [int](Get-JsonProp (Get-MojazTickerTemplate) 'Layer')
    if ($layer -le 0) { return }
    $ticker = $script:OnAir[$layer]
    if ([string](Get-JsonProp $ticker 'Key') -ne $script:MojazTickerKey) { return }
    $stamp = Get-MojazRunSceneStamp -Playback $ticker
    if ($stamp -and $stamp -ceq (Read-MojazLayerStamp -Layer $layer)) { return @{ Layer = $layer; Stamp = $stamp } }
}

function Request-MojazTickerReturn {
    <#
        The bulletin is over; the strip goes back, but not this instant.

        The scene is still playing its outro, and putting the strip back
        underneath it would have both on screen for those few seconds - the
        overlap the stand-down existed to avoid. So the moment is booked and
        the tick carries it out, which also keeps this off the stack of
        whatever ended the bulletin.
    #>
    param($Playback)
    if (-not $script:MojazTickerReturn) { return $false }
    $outro = Get-JsonProp $Playback 'OutroSeconds'
    if ($null -eq $outro) { $outro = Get-JsonProp (Get-MojazSceneTiming) 'OutroSeconds' }
    $after = if ([double]$outro -gt 0) { [double]$outro } else { 1.0 }
    $script:MojazTickerReturn.At = (Get-Date).AddSeconds($after)
    return $true
}

function Update-MojazTickerReturn {
    <# Puts the strip back when its moment arrives. Called from the tick. #>
    if (-not $script:MojazTickerReturn -or -not $script:MojazTickerReturn.At) { return }
    if ((Get-Date) -lt [datetime]$script:MojazTickerReturn.At) { return }
    $pending = $script:MojazTickerReturn
    $script:MojazTickerReturn = $null
    $template = Get-MojazTickerTemplate
    if (-not $template) { return }
    Write-BridgeLog 'Mojaz finished: putting the news strip back.'
    $options = @{}
    if (Get-JsonProp $pending 'ReviewedLayer') {
        $observed = Read-MojazLayerStamp -Layer ([int]$pending.ReviewedLayer)
        # Cinegy may keep the exited ticker's playlist item active. It is
        # safe to bring the strip back over its own item or an empty layer.
        if (-not $observed -or ($observed -cne 'empty' -and $observed -cne (Get-JsonProp $pending 'ReviewedStamp'))) { return }
        $options = @{ ExpectedLayer = [int]$pending.ReviewedLayer; ExpectedLayerStamp = $observed }
    }
    if ((Get-JsonProp $pending 'MadarOperatorName') -and (Get-JsonProp $pending 'MadarRole') -in @('bulletinStart','bulletinSchedule')) {
        $options.ScheduledOperatorName = $pending.MadarOperatorName
        $options.ScheduledOperatorRole = $pending.MadarRole
    }
    Invoke-ShowTemplateResult -Key $script:MojazTickerKey -Variables @{} `
        -ChatId ([long]$pending.ChatId) -UserId ([long]$pending.UserId) @options | Out-Null
}

function Clear-MojazForUrgent {
    <#
        The urgent wins, always.

        Anything that puts the urgent on air takes the bulletin off first -
        including a scheduled or automated one, which is why this lives in the
        show pipeline and not behind a button. The operator is told, not
        asked: the moment an urgent goes out is the wrong moment for a
        question. The asking happens earlier, before the send.
    #>
    param([long]$ChatId = 0, [long]$UserId = 0)
    if (-not $script:MojazPlayback) { return $false }
    $name = [string]$script:MojazPlayback.BulletinName
    if (-not (Stop-MojazPlayback -UserId $UserId -Quiet)) { return $false }
    Write-BridgeLog 'Mojaz pulled: the urgent template takes the air.'
    Add-AuditEntry (T 'mjp.pulledForUrgent' $name $(Format-UserAuditActor -UserId $UserId))
    if ($ChatId -gt 0) { Send-TelegramMessage -ChatId $ChatId -Text (T 'mjp.leftForUrgent' $name) }
    return $true
}

function Set-MojazPendingUrgent {
    <# An urgent held back until the bulletin finishes. Held in memory only:
       it is a wait of a minute or two, and a bridge that restarts in the
       middle of one has no bulletin left to wait for. #>
    param([Parameter(Mandatory)][string]$Key, [hashtable]$Variables = @{},
        [int]$AutoHideSeconds = 0, [Parameter(Mandatory)][long]$ChatId, [long]$UserId = 0)
    $script:MojazPendingUrgent = @{
        Key = $Key; Variables = $Variables; AutoHideSeconds = $AutoHideSeconds
        ChatId = $ChatId; UserId = $UserId
    }
}

function Update-MojazPendingUrgent {
    <# Called where a run ends, however it ends. #>
    if (-not $script:MojazPendingUrgent) { return $false }
    $pending = $script:MojazPendingUrgent
    $script:MojazPendingUrgent = $null
    Send-TelegramMessage -ChatId ([long]$pending.ChatId) -Text (T 'mjp.endedUrgentNow')
    Invoke-ShowTemplateResult -Key ([string]$pending.Key) -Variables ([hashtable]$pending.Variables) `
        -ChatId ([long]$pending.ChatId) -UserId ([long]$pending.UserId) -AutoHideSeconds ([int]$pending.AutoHideSeconds) | Out-Null
    return $true
}

function Get-MojazUrgentConflictKeyboard {
    <# Asked before the urgent goes out, while a bulletin is running. "Now" is
       first because that is what an urgent usually means. #>
    return @{ inline_keyboard = @(
            , @( (New-Button (T 'mjp.nowBulletinLeaves') 'urgent:now' -Style danger) )
            , @( (New-Button (T 'mjp.afterBulletinEnds') 'urgent:after') )
            , @( (New-Button (T 'common.cancel') 'cancel') )
        ) }
}

function Get-MojazUrgentWaitKeyboard {
    <# Asked before the bulletin starts, while the urgent is on air. Waiting
       is first here: the bulletin is the thing that yields. #>
    return @{ inline_keyboard = @(
            , @( (New-Button (T 'mjp.afterUrgentLeaves') 'mojaz:playafter' -Style success) )
            , @( (New-Button (T 'mjp.startDespiteUrgent') 'mojaz:playnow') )
            , @( (New-Button (T 'common.cancel') 'mojaz:refresh') )
        ) }
}

function Start-MojazAfterUrgent {
    <#
        "Start once the urgent is gone", booked as an ordinary appointment due
        now. The queue already knows how to hold a due bulletin while the air
        is busy and start it the moment it clears, so this needs no waiting
        machinery of its own - and it survives a restart, and can be cancelled
        from the appointments screen like any other.
    #>
    param([Parameter(Mandatory)][long]$ChatId, [long]$UserId = 0)
    if ($UserId -eq 0) { $UserId = $ChatId }
    $bulletin = Get-MojazSelected -ChatId $ChatId
    if (-not $bulletin) { Show-MojazLibraryScreen -ChatId $ChatId -UserId $UserId; return $false }
    if (-not (Add-MojazSchedule -BulletinId ([string]$bulletin.Id) -ScheduledAt ([datetimeoffset]::Now) -ChatId $ChatId -UserId $UserId)) {
        Send-TelegramMessage -ChatId $ChatId -Text (T 'mjp.slotNotHeld')
        return $false
    }
    Add-AuditEntry (T 'mjp.heldUntilAfterUrgent' $([string]$bulletin.Name) $(Format-UserAuditActor -UserId $UserId))
    Send-TelegramMessage -ChatId $ChatId -Text (T 'mjp.startsWhenUrgentLeaves' $([string]$bulletin.Name))
    Show-MojazScreen -ChatId $ChatId -UserId $UserId
    return $true
}

function Send-MojazPendingUrgentNow {
    <# The urgent goes out at once; the pipeline pulls the bulletin off as it
       passes through. #>
    param([Parameter(Mandatory)][long]$ChatId, [long]$UserId = 0)
    if ($UserId -eq 0) { $UserId = $ChatId }
    if (-not $script:MojazPendingUrgent) {
        Send-TelegramMessage -ChatId $ChatId -Text (T 'mjp.noUrgentWaiting') -ReplyMarkup (Get-MainMenuKeyboard -ChatId $ChatId -UserId $UserId)
        return $false
    }
    $pending = $script:MojazPendingUrgent
    $script:MojazPendingUrgent = $null
    Invoke-ShowTemplateResult -Key ([string]$pending.Key) -Variables ([hashtable]$pending.Variables) `
        -ChatId $ChatId -UserId $UserId -AutoHideSeconds ([int]$pending.AutoHideSeconds) | Out-Null
    return $true
}

function Confirm-MojazPendingUrgent {
    <# It waits. The bulletin's own ending sends it. #>
    param([Parameter(Mandatory)][long]$ChatId, [long]$UserId = 0)
    if ($UserId -eq 0) { $UserId = $ChatId }
    if (-not $script:MojazPendingUrgent) {
        Send-TelegramMessage -ChatId $ChatId -Text (T 'mjp.noUrgentWaiting') -ReplyMarkup (Get-MainMenuKeyboard -ChatId $ChatId -UserId $UserId)
        return $false
    }
    Add-AuditEntry (T 'mjp.urgentHeld' $(Format-UserAuditActor -UserId $UserId))
    Send-TelegramMessage -ChatId $ChatId -Text (T 'mjp.urgentWaits') -ReplyMarkup (Get-MainMenuKeyboard -ChatId $ChatId -UserId $UserId)
    return $true
}

function Test-MojazOnAirLayer {
    <# Is the bulletin's layer occupied - by a run, or by a scene the bridge
       itself put there and has not taken down? #>
    if ($script:MojazPlayback) { return $true }
    $template = Get-MojazTemplate
    if (-not $template) { return $false }
    return $script:OnAir.ContainsKey([int]$template.Layer)
}

function Stop-MojazForLayer {
    <#
        The bulletin's layer is being taken off air by something that is not
        this screen - the hide button on the main menu, an exit, hide-all.

        The run has to end with it. Left alone it would keep writing rows into
        a scene nobody can see and then send an EXIT of its own, long after the
        operator believed it was gone. The caller is already removing the
        layer, so this does not exit again - it only closes the run.
    #>
    param([Parameter(Mandatory)][int]$Layer, [switch]$SkipTickerReturn)
    if (-not $script:MojazPlayback) { return $false }
    if ((Get-MojazRunLayer -Playback $script:MojazPlayback) -ne $Layer) { return $false }
    $playback = $script:MojazPlayback
    $script:MojazPlayback = $null
    Clear-MojazPlaybackState
    Write-MojazRunEnd -Playback $playback
    if ([string]$playback.ScheduleId) {
        Set-MojazScheduleStatus -ScheduleId ([string]$playback.ScheduleId) -Status 'completed' -Fields @{ CompletedAt = [datetimeoffset]::Now.ToString('o') } | Out-Null
    }
    Write-BridgeLog "Mojaz playback ended: layer $Layer was taken off air."
    if ($SkipTickerReturn) { $script:MojazTickerReturn = $null }
    else { Request-MojazTickerReturn -Playback $playback | Out-Null }
    return $true
}

function Hide-MojazOnAir {
    <# The main menu's way out of a bulletin: stop the run if there is one, and
       leave by EXIT so the scene plays its outro instead of being cut. #>
    param([Parameter(Mandatory)][long]$ChatId, [long]$UserId = 0)
    if ($UserId -eq 0) { $UserId = $ChatId }
    $template = Get-MojazTemplate
    if (-not $template) {
        Send-TelegramMessage -ChatId $ChatId -Text (T 'mjp.noTemplate') -ReplyMarkup (Get-MainMenuKeyboard -ChatId $ChatId -UserId $UserId)
        return $false
    }
    if ($script:MojazPlayback) {
        # Stop-MojazPlayback exits the layer itself.
        $key = Get-MojazRunDesignKey -Playback $script:MojazPlayback
        if ($key -ne $script:MojazTemplateKey) {
            $layer = Get-MojazRunLayer -Playback $script:MojazPlayback
            if (-not (Test-TemplateAccess -Key $key -Layer $layer -ChatId $ChatId -UserId $UserId).Allowed) { return $false }
        }
        if (-not (Stop-MojazPlayback -UserId $UserId -Quiet)) { return $false }
    }
    elseif ($script:OnAir.ContainsKey([int]$template.Layer)) {
        Invoke-ExitLayer -Layer ([int]$template.Layer) -ChatId $ChatId -UserId $UserId | Out-Null
    }
    else {
        Send-TelegramMessage -ChatId $ChatId -Text (T 'mjp.notOnAir') -ReplyMarkup (Get-MainMenuKeyboard -ChatId $ChatId -UserId $UserId)
        return $false
    }
    Add-AuditEntry (T 'mjp.hidden' $(Format-UserAuditActor -UserId $UserId))
    Send-TelegramMessage -ChatId $ChatId -Text (T 'mjp.left') -ReplyMarkup (Get-MainMenuKeyboard -ChatId $ChatId -UserId $UserId)
    return $true
}

function Get-MojazPlaybackFile {
    return (Join-Path $logDir 'mojaz-playback.json')
}

function Save-MojazPlaybackState {
    <#
        The run, on disk, so a restart does not abandon a bulletin on air.

        Everything else the bridge holds survives a restart - what is on air,
        the auto-hide timers, the reminders, the schedule - and the bulletin
        playback was the one exception. When the bridge went down mid-run the
        scene stayed exactly where it was, looping, with nobody left to write
        the next row into it or to send the EXIT that ends it; an operator had
        to take it off by hand.

        Written once at the start, not on every row: the plan holds absolute
        moments measured from StartedAt, so where a run has got to is a
        subtraction, not a thing to keep writing down.
    #>
    if (-not $script:MojazPlayback) { return $false }
    try {
        $playback = $script:MojazPlayback
        $state = [ordered]@{
            StartedAt = [string]$playback.StartedAt
            BulletinId = [string]$playback.BulletinId
            BulletinName = [string]$playback.BulletinName
            ScheduleId = [string](Get-JsonProp $playback 'ScheduleId')
            MadarOperatorName = [string](Get-JsonProp $playback 'MadarOperatorName')
            OperationId = [string](Get-JsonProp $playback 'OperationId')
            AirStartedAt = [string](Get-JsonProp $playback 'AirStartedAt')
            TemplateImage = [string](Get-JsonProp $playback 'TemplateImage')
            ActiveId = [string](Get-JsonProp $playback 'ActiveId')
            ActiveIdConfirmed = [bool](Get-JsonProp $playback 'ActiveIdConfirmed')
            ReviewedLayer = [int](Get-JsonProp $playback 'ReviewedLayer')
            DesignKey = [string](Get-JsonProp $playback 'DesignKey')
            DesignFields = @(Get-JsonProp $playback 'DesignFields' | Where-Object { $_ })
            VariableTypes = Get-JsonProp $playback 'VariableTypes'
            OutroSeconds = Get-JsonProp $playback 'OutroSeconds'
            ChatId = [long]$playback.ChatId
            UserId = [long]$playback.UserId
            ExitAtSeconds = [double]$playback.ExitAtSeconds
            SyncToLoop = [bool]$playback.SyncToLoop
            # A run whose exit could not be confirmed is frozen, not finished.
            # The flag has to outlive the process with the run it describes, or
            # a restart would pick the bulletin back up and start writing rows
            # into a scene whose state nobody established.
            StopFailed = [bool](Get-JsonProp $playback 'StopFailed')
            FieldsBlocked = [bool](Get-JsonProp $playback 'FieldsBlocked')
            # The promise to put the news strip back. It lived only in memory,
            # so a restart mid-bulletin lost it: the bulletin resumed correctly
            # and ended correctly, then Request-MojazTickerReturn found nothing
            # to arm - and the strip, a permanent graphic, stayed off air with
            # nothing left that would ever return it. The bridge believed it had
            # ended the bulletin cleanly and said so.
            TickerReturnChatId = [long]$(if ($script:MojazTickerReturn) { Get-JsonProp $script:MojazTickerReturn 'ChatId' } else { 0 })
            TickerReturnUserId = [long]$(if ($script:MojazTickerReturn) { Get-JsonProp $script:MojazTickerReturn 'UserId' } else { 0 })
            TickerReturnLayer = [int](Get-JsonProp $script:MojazTickerReturn 'ReviewedLayer')
            TickerReturnStamp = [string](Get-JsonProp $script:MojazTickerReturn 'ReviewedStamp')
            Rows = @($playback.Rows)
            Plan = @($playback.Plan)
        }
        return (Write-BridgeValidatedJson -Path (Get-MojazPlaybackFile) -Json ($state | ConvertTo-Json -Depth 8))
    }
    catch { Write-BridgeLog "Could not write mojaz-playback.json: $($_.Exception.Message)" 'WARN'; return $false }
}

function Clear-MojazPlaybackState {
    Remove-Item -LiteralPath (Get-MojazPlaybackFile) -Force -ErrorAction SilentlyContinue
}

function Restore-MojazPlayback {
    <#
        Picks a bulletin back up where the clock says it should be.

        The plan's moments are absolute from the start of the run, which is
        what makes this possible at all: elapsed time alone says which row is
        due, so the run rejoins its own schedule instead of restarting.

        Three endings. The layer is no longer the bulletin's - somebody dealt
        with it already - so the file is dropped. The run is past its exit -
        the scene is looping with nobody to end it - so it is ended. Otherwise
        it resumes, and the administrators are told either way, because a
        bulletin that carried on across a restart is not something to discover
        from the screen.
    #>
    param([datetime]$Now = (Get-Date))
    $path = Get-MojazPlaybackFile
    if (-not (Test-Path -LiteralPath $path)) { return $false }
    try { $state = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json -AsHashtable }
    catch {
        Write-BridgeLog "Could not read mojaz-playback.json: $($_.Exception.Message)" 'WARN'
        Clear-MojazPlaybackState
        return $false
    }
    Clear-MojazPlaybackState
    # Rearmed before any of the three endings below, because two of them end
    # the bulletin and both must be able to put the news strip back. Without
    # this the promise died with the process: the bulletin resumed correctly,
    # ended correctly, and Request-MojazTickerReturn then found nothing to arm
    # - leaving a permanent graphic off air with nothing that would ever
    # return it, while the bridge reported a clean ending.
    $tickerChat = [long](Get-JsonProp $state 'TickerReturnChatId')
    if ($tickerChat -gt 0) {
        $script:MojazTickerReturn = @{
            At = $null; ChatId = $tickerChat; UserId = [long](Get-JsonProp $state 'TickerReturnUserId')
            MadarOperatorName = $(if ((Get-JsonProp $state 'TickerReturnUserId') -eq (Get-JsonProp $state 'UserId')) { Get-JsonProp $state 'MadarOperatorName' })
            MadarRole = $(if (Get-JsonProp $state 'ScheduleId') { 'bulletinSchedule' } else { 'bulletinStart' })
            ReviewedLayer = [int](Get-JsonProp $state 'TickerReturnLayer')
            ReviewedStamp = [string](Get-JsonProp $state 'TickerReturnStamp')
        }
    }
    $startedAt = [datetime]::MinValue
    if (-not [datetime]::TryParse([string](Get-JsonProp $state 'StartedAt'), [ref]$startedAt)) { return $false }
    $reviewedLayer = [int](Get-JsonProp $state 'ReviewedLayer')
    $designKey = Get-MojazRunDesignKey -Playback $state
    $designFields = @(Get-JsonProp $state 'DesignFields' | Where-Object { $_ })
    if ($designKey -ne $script:MojazTemplateKey -and (-not $reviewedLayer -or -not $designFields.Count -or
        @($designFields | Where-Object { -not (Get-JsonProp $_ 'Name') }).Count -gt 0)) { return $false }
    $layer = Get-MojazRunLayer -Playback $state
    if ($layer -le 0) { return $false }
    # Only if the bulletin's scene is still the thing on that layer. Anything
    # else means it has already been dealt with, and this must not touch a
    # layer that now belongs to something else.
    if (-not $reviewedLayer -and (-not $script:OnAir.ContainsKey($layer) -or
        [string](Get-JsonProp $script:OnAir[$layer] 'Key') -ne [string]$script:MojazTemplateKey)) {
        return $false
    }
    $elapsed = ($Now - $startedAt).TotalSeconds
    # The engine's own start beats the bridge's note of it: it survives the
    # restart intact, and it is what the scene's loop is actually running to.
    $engineStart = [datetime]::MinValue
    if ([datetime]::TryParse([string](Get-JsonProp $state 'AirStartedAt'), [System.Globalization.CultureInfo]::InvariantCulture,
            [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$engineStart)) {
        $fromEngine = ($Now.ToUniversalTime() - $engineStart.ToUniversalTime()).TotalSeconds
        if ($fromEngine -ge 0) { $elapsed = $fromEngine }
    }
    $exitAt = [double](Get-JsonProp $state 'ExitAtSeconds')
    $name = [string](Get-JsonProp $state 'BulletinName')
    $chat = [long](Get-JsonProp $state 'ChatId')
    $user = [long](Get-JsonProp $state 'UserId')
    # A template key can be reused by a newer run. Both postbox writes and exit
    # must belong to the engine identity confirmed for this saved run, never
    # the unconfirmed client EventId retained when SHOW verification failed.
    $expectedStamp = Get-MojazRunSceneStamp -Playback $state
    $observedStamp = ''
    $probeClock = [System.Diagnostics.Stopwatch]::StartNew()
    $attempt = 0
    if ($expectedStamp) {
        # A missing read at startup used to discard the run before the engine
        # could answer a second time. A positively identified replacement is final.
        for ($attempt = 1; $attempt -le 3; $attempt++) {
            if ($attempt -gt 1) { Start-Sleep -Milliseconds 500 }
            $observedStamp = Read-MojazLayerStamp -Layer $layer
            if ($observedStamp) { break }
            Write-BridgeLog "Bulletin recovery: layer $layer identity unavailable on read $attempt of 3." 'WARN'
        }
    }
    if (-not $expectedStamp -or $observedStamp -cne $expectedStamp) {
        $reason = if (-not $expectedStamp) { 'saved identity was unconfirmed' }
            elseif (-not $observedStamp) { 'live identity was unavailable after three reads' }
            elseif ($observedStamp -eq 'empty') { 'layer is empty' }
            else { 'layer contains a different scene' }
        Write-BridgeLog "Refused to restore bulletin '$name' on layer $layer. Reason: $reason." 'WARN'
        Send-AdminBroadcast -Text (T 'mjp.notResumed' $name) | Out-Null
        return $false
    }
    if ($attempt -gt 1) { $elapsed += $probeClock.Elapsed.TotalSeconds }
    $rows = @(Get-JsonProp $state 'Plan')
    $index = @($rows | Where-Object { [double](Get-JsonProp $_ 'AtSeconds') -le $elapsed }).Count - 1
    if ($index -lt 0) { $index = 0 }
    $script:MojazPlayback = @{
        Index = $index; ChatId = $chat; UserId = $user
        Clock = [System.Diagnostics.Stopwatch]::StartNew()
        # The run rejoins its own timeline: the clock starts at zero now, and
        # the offset carries everything that happened before the restart.
        ClockOffset = $elapsed
        Rows = @(Get-JsonProp $state 'Rows')
        Plan = @(Get-JsonProp $state 'Plan')
        ExitAtSeconds = $exitAt
        SyncToLoop = [bool](Get-JsonProp $state 'SyncToLoop')
        BulletinId = [string](Get-JsonProp $state 'BulletinId')
        BulletinName = $name
        ScheduleId = [string](Get-JsonProp $state 'ScheduleId')
        MadarOperatorName = [string](Get-JsonProp $state 'MadarOperatorName')
        OperationId = [string](Get-JsonProp $state 'OperationId')
        StartedAt = [string](Get-JsonProp $state 'StartedAt')
        AirStartedAt = [string](Get-JsonProp $state 'AirStartedAt')
        TemplateImage = [string](Get-JsonProp $state 'TemplateImage')
        ActiveId = [string](Get-JsonProp $state 'ActiveId')
        ActiveIdConfirmed = [bool](Get-JsonProp $state 'ActiveIdConfirmed')
        # Recovery established scene ownership on this layer, including for a
        # scheduled bulletin. Later ticks must recheck it before writing or exiting.
        ReviewedLayer = $layer
        DesignKey = $designKey
        DesignFields = $designFields
        VariableTypes = Get-JsonProp $state 'VariableTypes'
        OutroSeconds = Get-JsonProp $state 'OutroSeconds'
        # Carried across the restart with the run it describes: a bulletin
        # frozen by an unconfirmed exit must not start writing rows again just
        # because the process came back.
        StopFailed = [bool](Get-JsonProp $state 'StopFailed')
        FieldsBlocked = [bool](Get-JsonProp $state 'FieldsBlocked')
    }
    if ($script:MojazPlayback.StopFailed) {
        $script:MojazPlayback.Clock.Stop()
        Save-MojazPlaybackState | Out-Null
        return $true
    }
    if ($elapsed -ge $exitAt) {
        Write-BridgeLog "A bulletin ('$name') was still on air after a restart and past its end; requesting exit on layer $layer." 'WARN'
        $ended = Stop-MojazPlayback -Quiet -ExpectedLayerStamp $expectedStamp
        if ($ended) { Send-AdminBroadcast -Text (T 'mjp.pastItsTime' $name) | Out-Null }
        return $ended
    }
    if ($designFields.Count -and -not (Test-MojazAlternateFieldIsolation -Layer $layer -Fields $designFields)) {
        Set-MojazPlaybackStopFailed -Playback $script:MojazPlayback -FieldsBlocked | Out-Null
        return $true
    }
    $currentValues = Get-MojazRunRowVariables -Row $script:MojazPlayback.Rows[$index] -Playback $script:MojazPlayback
    $types = Get-JsonProp $script:MojazPlayback 'VariableTypes'
    $resumeResult = Send-PostboxValues -AirServerAddress $config.AirServerAddress -AirChannelNumber $config.AirChannelNumber `
        -Values $currentValues -Types ($types ?? @{}) -TimeoutSec (Get-AirTimeout)
    if (-not $resumeResult.Success) {
        Write-BridgeLog "Could not restore bulletin '$name' row $($index + 1): $($resumeResult.Error)" 'WARN'
        Stop-MojazPlayback -Quiet -ExpectedLayerStamp $expectedStamp | Out-Null
        return $false
    }
    Save-MojazPlaybackState | Out-Null
    Write-BridgeLog "Resumed the bulletin '$name' after a restart at row $($index + 1) of $(@($script:MojazPlayback.Rows).Count), $([int]$elapsed)s in."
    Send-AdminBroadcast -Text (T 'mjp.resumed' $name $($index + 1)) | Out-Null
    return $true
}

function Update-MojazPlayback {
    <#
        One step of the bulletin, called from the tick.

        Rows after the first are pushed through the postbox, which is what
        changes a running scene's values without restarting it.

        Each moment is absolute, measured from the start of the run, so a slow
        send delays its own row and none of the ones behind it. The tick is
        about a second apart - too coarse for a fade that lasts just over a
        second - so once a moment is close this waits out the remainder itself
        and sends on time. That blocks the bot for at most PreRoll, once per
        row, which is the price of landing inside the window.
    #>
    if (-not $script:MojazPlayback) { return }
    # A run whose exit was never confirmed may not write again: the scene's
    # state is unknown, and writing into it would be guessing. It stays here so
    # its stop button still works and a restart still finds it.
    if ([bool](Get-JsonProp $script:MojazPlayback 'StopFailed')) { return }
    $rows = @($script:MojazPlayback.Rows)
    $index = [int]$script:MojazPlayback.Index
    $isLast = ($index -ge ($rows.Count - 1))
    $moment = if ($isLast) { [double]$script:MojazPlayback.ExitAtSeconds } else { [double]$script:MojazPlayback.Plan[$index + 1].AtSeconds }
    # Sent early by the measured round trip, so it arrives at the moment
    # rather than after it. Calibrate against air, not against theory.
    $target = $moment - ((Get-SettingInt 'MojazSyncLeadMs' 120) / 1000.0)
    if ((Get-MojazElapsedSeconds) -lt ($target - $script:MojazPreRollSeconds)) { return }
    $remaining = $target - (Get-MojazElapsedSeconds)
    if ($remaining -gt 0) {
        Start-Sleep -Milliseconds ([int][math]::Min(($script:MojazPreRollSeconds * 1000), ($remaining * 1000)))
    }
    if ($isLast) {
        Write-BridgeLog "Mojaz playback finished after $($rows.Count) row(s)"
        # Read before the stop, which clears the state it lives in.
        $finishedName = [string]$script:MojazPlayback.BulletinName
        $finishedChat = [long]$script:MojazPlayback.ChatId
        # Announced AFTER the stop and only if the stop succeeded. It used to be
        # sent first, so a failed exit told the operator "خرج عن الهواء" about a
        # scene still looping on air - the bridge's own message arguing against
        # the screen. Set-MojazPlaybackStopFailed sends its own warning instead.
        $stopped = Stop-MojazPlayback -Quiet
        # Every other way a bulletin ends says so already - a button press, an
        # urgent taking over, a failed row. This is the one that finishes on
        # its own minutes after the operator stopped watching.
        if ($stopped -and (Get-Setting 'MojazNotifyOnFinish')) {
            Send-TelegramMessage -ChatId $finishedChat -Text (T 'mjp.endedAndLeft' $finishedName)
        }
        return
    }
    if ((Get-JsonProp $script:MojazPlayback 'ReviewedLayer') -and -not (Confirm-MojazReviewedRunScene -Playback $script:MojazPlayback)) { return }
    $fields = @(Get-JsonProp $script:MojazPlayback 'DesignFields' | Where-Object { $_ })
    if ($fields.Count -and -not (Test-MojazAlternateFieldIsolation -Layer (Get-MojazRunLayer -Playback $script:MojazPlayback) -Fields $fields)) {
        Set-MojazPlaybackStopFailed -Playback $script:MojazPlayback -FieldsBlocked | Out-Null
        return
    }
    $index++
    $values = Get-MojazRunRowVariables -Row $rows[$index] -Playback $script:MojazPlayback
    $types = Get-JsonProp $script:MojazPlayback 'VariableTypes'
    $result = Send-PostboxValues -AirServerAddress $config.AirServerAddress -AirChannelNumber $config.AirChannelNumber `
        -Values $values -Types ($types ?? @{}) -TimeoutSec (Get-AirTimeout)
    if (Get-Setting 'LogAirXml') { Write-BridgeLog "Mojaz POSTBOX XML: $($result.Xml)" }
    if (-not $result.Success) {
        Write-BridgeLog "Mojaz row $($index + 1) failed: $($result.Error)" 'WARN'
        Send-TelegramMessage -ChatId ([long]$script:MojazPlayback.ChatId) -Text (T 'mjp.stoppedAtRow' $($index + 1) $($result.Error))
        Stop-MojazPlayback -Quiet | Out-Null
        return
    }
    $script:MojazPlayback.Index = $index
}

function Update-MojazImageCleanup {
    <#
        Pictures whose row is gone.

        Deleting a row does not delete its picture, because the same file may
        be on air in the run that is playing, or referenced by another
        bulletin. So the sweep is deliberately narrow: only files this bridge
        named itself, only inside the bulletin's own picture folder, only when
        no saved row and no running snapshot mentions them, and only once they
        are a day old - long enough that a picture uploaded for a row still
        being written is never taken out from under it.
    #>
    param([int]$MinimumAgeHours = 0, [switch]$Force)
    # Once an hour, not once a tick. This walks a directory, and it was doing
    # so on the polling thread every time round the loop - for a job whose
    # whole premise is that nothing has touched those files in a day.
    if (-not $Force -and $script:LastMojazImageSweep -and ((Get-Date) - $script:LastMojazImageSweep).TotalMinutes -lt 60) { return 0 }
    $script:LastMojazImageSweep = Get-Date
    if ($MinimumAgeHours -le 0) { $MinimumAgeHours = Get-SettingInt 'MojazImageKeepHours' 48 }
    # Zero turns the sweep off: a newsroom that wants to keep every picture it
    # ever uploaded is allowed to.
    if ($MinimumAgeHours -le 0) { return 0 }
    $directories = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $defaultDirectory = Get-MojazUploadDirectory
    if ($defaultDirectory -and (Test-MojazUploadDirectoryPath -Directory $defaultDirectory)) { [void]$directories.Add($defaultDirectory) }
    $store = Get-TemplateStore
    foreach ($key in @($store.Order)) {
        if ($key -eq $script:MojazTemplateKey -or -not (Test-MojazDesignTemplate -Key $key -Template $store.Map[$key])) { continue }
        $designDirectory = Get-MojazDesignUploadDirectory -Scene ([string](Get-JsonProp $store.Map[$key] 'Path'))
        if ($designDirectory) { [void]$directories.Add($designDirectory) }
    }
    if (-not $directories.Count) { return 0 }
    $referenced = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $attached = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $rows = [System.Collections.Generic.List[object]]::new()
    foreach ($bulletin in @(Get-JsonProp $script:MojazLibrary 'Bulletins')) {
        foreach ($row in @(Get-JsonProp $bulletin 'Rows')) { $rows.Add($row) }
    }
    if ($script:MojazPlayback) {
        foreach ($row in @($script:MojazPlayback.Rows)) { $rows.Add($row) }
    }
    foreach ($row in $rows) {
        $image = [string](Get-JsonProp $row 'Image')
        if ($image) { $referenced.Add((Split-Path -Path $image -Leaf)) | Out-Null }
        $media = Get-JsonProp $row 'MediaFields'
        $paths = if ($media -is [System.Collections.IDictionary]) { $media.Values }
        elseif ($media) { $media.PSObject.Properties.Value }
        foreach ($path in $paths) {
            if ($path) { [void]$attached.Add([string]$path) }
        }
    }
    $cutoff = (Get-Date).AddHours(-1 * [math]::Max(1, $MinimumAgeHours))
    $removed = 0
    foreach ($directory in $directories) {
        foreach ($file in @(Get-ChildItem -LiteralPath $directory -File -ErrorAction SilentlyContinue)) {
            if ($file.Name -notmatch $script:MojazUploadPattern -or $file.LastWriteTime -gt $cutoff) { continue }
            if ($attached.Contains($file.FullName) -or $referenced.Contains($file.Name)) { continue }
            if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            try { Remove-Item -LiteralPath $file.FullName -Force -ErrorAction Stop; $removed++ }
            catch { Write-BridgeLog "Could not remove the orphaned Mojaz picture '$($file.Name)': $($_.Exception.Message)" 'WARN' }
        }
    }
    if ($removed -gt 0) { Write-BridgeLog "Removed $removed orphaned Mojaz picture(s)." }
    return $removed
}
