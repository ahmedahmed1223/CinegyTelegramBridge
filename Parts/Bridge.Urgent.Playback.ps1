#requires -Version 7
<#
    Dot-sourced by TelegramBridge.ps1. NOT a module: these functions must
    share the bridge script's scope and $script: state.

    The board on air: starting a run, walking it from the tick, the two ways a
    line can arrive, and the state that survives a restart mid-run.

    Split from Bridge.Urgent.ps1 before either was written. Bridge.Mojaz.ps1
    reached 2733 lines before it was cut into four, and the screens and the
    engine were the seam it was cut along.
#>

function Get-UrgentRunFile {
    return (Join-Path $logDir 'urgent-run.json')
}

function Get-UrgentManualFile {
    return (Join-Path $logDir 'urgent-manual.json')
}

function Get-UrgentElapsedSeconds {
    <# Monotonic, and anchored at the moment the scene actually went up.
       ClockOffset exists so a test can move time without a stopwatch. #>
    if (-not $script:UrgentBoardRun) { return 0.0 }
    return ([double]$script:UrgentBoardRun.Clock.Elapsed.TotalSeconds + [double]$script:UrgentBoardRun.ClockOffset)
}

function Save-UrgentRunState {
    <# Wall clock, not the stopwatch: after a restart the stopwatch is gone and
       this is the only thing that says how far in the run had got. #>
    if (-not $script:UrgentBoardRun) { return $false }
    $run = $script:UrgentBoardRun
    $state = [pscustomobject]@{
        SchemaVersion = 2
        SavedAt = (Get-Date).ToString('o')
        ElapsedSeconds = Get-UrgentElapsedSeconds
        Paused = [bool](Get-JsonProp $run 'Paused')
        StopFailed = [bool](Get-JsonProp $run 'StopFailed')
        StartedAt = [string]$run.StartedAt
        ChatId = [long]$run.ChatId
        UserId = [long]$run.UserId
        MadarRunName = [string](Get-JsonProp $run 'MadarRunName')
        Step = [int]$run.Step
        Steps = @($run.Steps)
        ExitAtSeconds = [double]$run.ExitAtSeconds
        BoardRevision = [int]$run.BoardRevision
        OperationId = [string]$run.OperationId
        Summary = [string]$run.Summary
        Scope = [string](Get-JsonProp $run 'Scope')
        ModeOverride = [string](Get-JsonProp $run 'ModeOverride')
        Layer = Get-JsonProp $run 'Layer'
    }
    if (-not (Write-BridgeValidatedJson -Path (Get-UrgentRunFile) -Json ($state | ConvertTo-Json -Depth 12))) {
        Write-BridgeLog 'Could not write the urgent board run state.' 'WARN'
        return $false
    }
    return $true
}

function Clear-UrgentRunState {
    $path = Get-UrgentRunFile
    if (Test-Path -LiteralPath $path) {
        try { Remove-Item -LiteralPath $path -Force -ErrorAction Stop }
        catch { Write-BridgeLog "Could not remove urgent-run.json: $($_.Exception.Message)" 'WARN' }
    }
}

function Clear-UrgentManualLiveForLayer {
    <#
        The "shown alone" record for a layer, dropped with the layer's
        on-air record.

        It was cleared only by its own hide button. A story taken off by its
        timer, by another operator, or by the engine left the record behind,
        so the story still read "on air" with a stop button that could only
        refuse - the live stamp it checks was already gone. Called from the
        one door every removal of an on-air record passes through.
    #>
    param([Parameter(Mandatory)][int]$Layer)
    $gone = @()
    foreach ($chatId in @($script:UrgentManualLive.Keys)) {
        if ([int](Get-UrgentProperty $script:UrgentManualLive[$chatId] 'Layer' 0) -eq $Layer) { $gone += $chatId }
    }
    if ($gone.Count -eq 0) { return 0 }
    foreach ($chatId in $gone) { $script:UrgentManualLive.Remove($chatId) | Out-Null }
    Save-UrgentManualState | Out-Null
    Write-BridgeLog "Urgent: the story shown alone on layer $Layer is no longer on air; its stop button is withdrawn for $($gone.Count) chat(s)."
    return $gone.Count
}

function Save-UrgentManualState {
    <# Persist the live manual show identity to disk so the hide button
       survives a restart. The operator was told a story is live and how
       to hide it; a restart must not take that promise off air with no
       way back.

       Also persists each user's manual/sequence choice and the per-chat
       selections, so table preferences survive a restart even when no
       manual show is active. #>
    $hasContent = ($script:UrgentManualLive -and $script:UrgentManualLive.Count -gt 0) -or
                  ($script:UrgentManualMode -and $script:UrgentManualMode.Count -gt 0) -or
                  ($script:UrgentSelections -and $script:UrgentSelections.Count -gt 0) -or
                  ($script:UrgentHomeMessage -and $script:UrgentHomeMessage.Count -gt 0)

    if (-not $hasContent) {
        $path = Get-UrgentManualFile
        # Backup-only startup is recoverable, so an intentional clear must
        # delete the backup first. If that fails, retain the primary and report
        # failure instead of leaving an old backup ready to resurrect itself.
        foreach ($manualPath in @("$path.bak", $path)) {
            if (-not (Test-Path -LiteralPath $manualPath)) { continue }
            try { Remove-Item -LiteralPath $manualPath -Force -ErrorAction Stop }
            catch {
                Write-BridgeLog "Could not clear urgent manual state: $($_.Exception.Message)" 'WARN'
                return $false
            }
        }
        return $true
    }
    $payload = [pscustomobject]@{
        SchemaVersion = 2
        SavedAt = (Get-Date).ToString('o')
        States = @($script:UrgentManualLive.GetEnumerator() | ForEach-Object {
            [pscustomobject]@{ ChatId = [long]$_.Key; State = $_.Value }
        })
        ManualMode = @($script:UrgentManualMode.GetEnumerator() | ForEach-Object {
            [pscustomobject]@{ UserId = [long]$_.Key; Mode = [bool]$_.Value }
        })
        Selections = @($script:UrgentSelections.GetEnumerator() | ForEach-Object {
            [pscustomobject]@{ ChatId = [string]$_.Key; Ids = @($_.Value) }
        })
        # The board message each chat works on, so a restart does not leave
        # open boards unrefreshed until somebody reopens them.
        HomeMessages = @($script:UrgentHomeMessage.GetEnumerator() | ForEach-Object {
            [pscustomobject]@{ ChatId = [long]$_.Key; MessageId = [int]$_.Value }
        })
    }
    if (-not (Write-BridgeValidatedJson -Path (Get-UrgentManualFile) -Json ($payload | ConvertTo-Json -Depth 8))) {
        Write-BridgeLog 'Could not write the urgent manual state.' 'WARN'
        return $false
    }
    return $true
}

function Import-UrgentManualState {
    <# Restore the manual show identity from disk at startup. Loads both
       $script:UrgentManualLive (hide button tokens) and
       $script:UrgentManualMode (per-chat manual/auto preference). #>
    $path = Get-UrgentManualFile
    if (-not (Test-Path -LiteralPath $path) -and -not (Test-Path -LiteralPath "$path.bak")) { return }
    try {
        # Save already maintains a validated backup. Use it on a torn primary
        # so a restart does not discard the operator's manual controls.
        $manualRead = Read-BridgeValidatedJson -Path $path
        $payload = if ($manualRead) { $manualRead.Data } else { $null }
    }
    catch {
        Write-BridgeLog "Could not read urgent-manual.json: $($_.Exception.Message)" 'WARN'
        return
    }
    if (-not $payload) { return }
    # Nonzero, not positive: a group chat's id is negative, and "greater
    # than zero" quietly dropped every group's row on each restart.
    $states = Get-JsonProp $payload 'States'
    if ($states) {
        foreach ($entry in @($states)) {
            $cid = 0L
            $manualState = Get-JsonProp $entry 'State'
            if ([long]::TryParse([string](Get-JsonProp $entry 'ChatId'), [ref]$cid) -and $cid -ne 0 -and $manualState) {
                $script:UrgentManualLive[$cid] = $manualState
            }
        }
    }
    $modes = Get-JsonProp $payload 'ManualMode'
    if ($modes) {
        foreach ($entry in @($modes)) {
            # Keyed by user since 8.71.3; a file from before carries ChatId,
            # which for the private chats it was written from is the user.
            $uid = 0L
            [long]::TryParse([string](Get-JsonProp $entry 'UserId'), [ref]$uid) | Out-Null
            if ($uid -eq 0) { [long]::TryParse([string](Get-JsonProp $entry 'ChatId'), [ref]$uid) | Out-Null }
            if ($uid -gt 0) { $script:UrgentManualMode[$uid] = [bool](Get-JsonProp $entry 'Mode') }
        }
    }
    $selections = Get-JsonProp $payload 'Selections'
    if ($selections) {
        foreach ($entry in @($selections)) {
            $cid = [string](Get-JsonProp $entry 'ChatId')
            if ($cid) { $script:UrgentSelections[$cid] = @(Get-JsonProp $entry 'Ids') }
        }
    }
    $homes = Get-JsonProp $payload 'HomeMessages'
    if ($homes) {
        foreach ($entry in @($homes)) {
            $cid = 0L
            $mid = 0
            if ([long]::TryParse([string](Get-JsonProp $entry 'ChatId'), [ref]$cid) -and
                [int]::TryParse([string](Get-JsonProp $entry 'MessageId'), [ref]$mid) -and $cid -ne 0 -and $mid -gt 0) {
                $script:UrgentHomeMessage[$cid] = $mid
            }
        }
    }
}

function Write-UrgentRunEnd {
    <#
        Closes the run that Start-UrgentBoardRun opened.

        Without this the whole run appears in the reports as one air_control
        SHOW of the urgent scene - which says a graphic went up, and nothing
        about how many breaking lines it carried or why it ended.
    #>
    param($Run, [string]$Reason = 'finished', [long]$UserId = 0, [long]$ChatId = 0)
    if (-not $Run) { return }
    $template = Get-UrgentTemplate
    Write-AuditRecord -OperationId ([string]$Run.OperationId) -EventName urgent_board_run -Result $Reason `
        -UserId $(if ($UserId -gt 0) { $UserId } else { [long]$Run.UserId }) `
        -UserName (Get-UserDisplayName -UserId ([long]$Run.UserId)) `
        -ChatId $(if ($ChatId -gt 0) { $ChatId } else { [long]$Run.ChatId }) -Action STOP `
        -Layer $(if ($template) { [int]$template.Layer } else { 0 }) -Target 'urgent-board' `
        -Count (@($Run.Steps).Count) -Values ([string]$Run.Summary)
}

function Test-UrgentBoardOnAir {
    <# Is the board's scene occupied - by a run, or by a scene the bridge put
       there and has not taken down? #>
    $template = Get-UrgentTemplate
    if (-not $template) { return $false }
    if ($script:UrgentBoardRun) { return $true }
    return $script:OnAir.ContainsKey([int]$template.Layer)
}

function Start-UrgentBoardRun {
    <#
        Shows the first breaking line, then leaves the rest to the tick.

        The run works from a plan built here and never reads the board again,
        so editing the table mid-run changes what plays next time, not what is
        on air now.

        The first line goes up through Invoke-ShowTemplateResult like any other
        graphic: maintenance mode, the layer policy, the live Cinegy check and
        the audit trail are all on the path, and this screen does not get to
        skip them because it has an engine behind it.
    #>
    param([Parameter(Mandatory)][long]$ChatId, [long]$UserId = 0, [switch]$SelectedOnly, [switch]$Force, $ReviewedPlan, [string]$ExpectedLayerStamp = '', [switch]$Quiet, [string]$ModeOverride = '')
    if ($UserId -eq 0) { $UserId = $ChatId }
    if (-not (Test-UrgentBoardAvailable)) {
        Send-TelegramMessage -ChatId $ChatId -Text (T 'urgp.boardOffOrNoTemplate')
        return $false
    }
    if ($script:UrgentBoardRun) {
        Send-TelegramMessage -ChatId $ChatId -Text (T 'urgp.alreadyRunning')
        return $false
    }
    $plan = $ReviewedPlan
    if (-not $plan) {
        $planResult = New-UrgentBoardPlan -ChatId $ChatId -SelectedOnly:$SelectedOnly -ModeOverride $ModeOverride
        if (-not $planResult.Success) {
            Send-TelegramMessage -ChatId $ChatId -Text (T 'urgp.didNotStart' $([string]$planResult.Error)) -ReplyMarkup (Get-UrgentBoardKeyboard -ChatId $ChatId)
            return $false
        }
        $plan = $planResult.Value
    }
    $steps = @($plan.Steps)
    $template = Get-UrgentTemplate

    # The board outranks the bulletin exactly as the single urgent does: the
    # scene is the same scene, and a bulletin left underneath it would keep
    # walking its own table behind a breaking line.
    if (-not $Force -and $script:MojazPlayback) {
        Send-TelegramMessage -ChatId $ChatId -Text (T 'urgp.bulletinOnAir') `
            -ReplyMarkup (Get-UrgentBoardKeyboard -ChatId $ChatId)
        return $false
    }

    # Raised for exactly one call. The rule that a manual urgent stops a
    # running board reads the same key this SHOW carries, so without the flag
    # the board would be stopped by the very command that starts it - and
    # stopped AFTER reaching air, leaving a breaking line up with no engine
    # behind it and no screen saying so.
    $script:UrgentBoardStarting = $true
    try {
        $result = Invoke-ShowTemplateResult -Key $script:MojazUrgentKey `
            -Variables (Get-UrgentItemVariables -Item $steps[0]) -ChatId $ChatId -UserId $UserId -ExpectedLayerStamp $ExpectedLayerStamp
    }
    finally { $script:UrgentBoardStarting = $false }
    if (-not $result -or -not $result.Success) {
        $reason = if ($result) { [string](Get-JsonProp $result 'Error') } else { (T 'urgp.showFailed') }
        Send-TelegramMessage -ChatId $ChatId -Text (T 'urgp.boardDidNotStart' $reason) -ReplyMarkup (Get-UrgentBoardKeyboard -ChatId $ChatId)
        return $false
    }

    $summary = Get-UrgentPlanSummary -Plan $plan -SelectedOnly:$SelectedOnly
    $script:UrgentBoardRun = @{
        Step = 0
        Layer = Get-JsonProp $template 'Layer'
        ChatId = $ChatId
        UserId = $UserId
        MadarRunName = Get-WebIntegrationOperatorName -Actor $UserId
        Clock = [System.Diagnostics.Stopwatch]::StartNew()
        ClockOffset = 0.0
        Steps = $steps
        ExitAtSeconds = [double]$plan.TotalSeconds
        BoardRevision = [int](Get-UrgentProperty $script:UrgentBoard 'Revision' 0)
        StartedAt = (Get-Date).ToString('o')
        Summary = $summary
        OperationId = "urgent-$([guid]::NewGuid().ToString('N'))"
        # 'all' takes a story added mid-run onto its end; 'selected' was a
        # hand-picked list and does not grow by itself.
        Scope = if ($SelectedOnly) { 'selected' } else { 'all' }
        ModeOverride = $ModeOverride
    }
    Write-AuditRecord -OperationId ([string]$script:UrgentBoardRun.OperationId) -EventName urgent_board_run -Result started `
        -UserId $UserId -UserName (Get-UserDisplayName -UserId $UserId) -ChatId $ChatId -Action START `
        -Layer $(if ($template) { [int]$template.Layer } else { 0 }) -Target 'urgent-board' `
        -Count ($steps.Count) -Values $summary
    Save-UrgentRunState | Out-Null
    Write-BridgeLog "Urgent board run started by $UserId - $summary"
    if ($SelectedOnly -and -not $Quiet) { Set-UrgentSelectedIds -ChatId $ChatId -Ids @() }
    if (Get-ConfirmedUrgentEventId -Result $result -Layer ([int]$template.Layer)) {
        Publish-UrgentWebNotice -Key $script:MojazUrgentKey -Layer ([int]$template.Layer) -UserId $UserId
    }
    foreach ($note in @(Get-UrgentProperty $plan 'Notes' @())) { Write-BridgeLog "Urgent board plan: $note" 'WARN' }
    Add-AuditEntry (T 'urgp.boardStarted' $($steps.Count) $(Format-UserAuditActor -UserId $UserId))
    # The SHOW's confirmation took the pressed message; the board comes back
    # over it and says the sequence is up and with which story.
    $first = [string](Get-JsonProp $steps[0] 'Text')
    if ($first.Length -gt 80) { $first = $first.Substring(0, 79) + '…' }
    if (-not $Quiet) { Show-UrgentBoardScreen -ChatId $ChatId -UserId $UserId -Notice (T 'urg.runStartedNotice' $($steps.Count) $first) }
    return $true
}

function Set-UrgentRunStopFailed {
    <#
        Freezes a run whose exit could not be confirmed and keeps it stoppable.

        A false answer, a thrown one, and a vanished template all land here:
        in each the scene's state is unknown, so the engine may not write
        again - but erasing the run would strand the breaking line on air with
        no engine and no retry. The flag is persisted, and the refusal it
        drives (Test-UrgentRunControl) survives a restart with it.
    #>
    param([Parameter(Mandatory)]$Run, [long]$ChatId = 0)
    $Run.Clock.Stop()
    $Run.Paused = $true
    $Run.StopFailed = $true
    $script:UrgentBoardRun = $Run
    Save-UrgentRunState | Out-Null
    if ($ChatId -gt 0) {
        Send-TelegramMessage -ChatId $ChatId -Text (T 'urgp.exitUnconfirmed')
    }
    return $false
}

function Stop-UrgentBoardRun {
    <#
        Ends the run.

        -NoExit is for the callers that are already taking the layer off air
        themselves: a hide, an exit, a manual urgent replacing this one. Exiting
        again there would play an outro over whatever took its place.
    #>
    param([long]$ChatId = 0, [long]$UserId = 0, [string]$Reason = 'stopped', [switch]$Quiet, [switch]$NoExit, [int]$MessageId = 0)
    if (-not $script:UrgentBoardRun) { return $false }
    $run = $script:UrgentBoardRun
    # Detach only in memory to avoid Invoke-ExitLayer's recursive stop callback.
    # Keep the durable snapshot until exit has actually succeeded.
    $script:UrgentBoardRun = $null
    if (-not $NoExit) {
        $chat = if ($ChatId -gt 0) { $ChatId } else { [long]$run.ChatId }
        $user = if ($UserId -gt 0) { $UserId } else { [long]$run.UserId }
        $exited = $false
        try {
            $template = Get-UrgentTemplate
            if ($template) {
                # -System: board teardown, not an operator asking to leave.
                $automaticName = if ($UserId -eq 0 -and $ChatId -eq 0) { [string](Get-JsonProp $run 'MadarRunName') } else { '' }
                $exited = Invoke-ExitLayer -Layer ([int]$template.Layer) -ChatId $chat -UserId $user -System -AutomaticOperatorName $automaticName -AutomaticRole started
            }
        }
        catch {
            # A missing template or a thrown exit cannot confirm removal.
            Write-BridgeLog "Urgent board exit attempt failed: $($_.Exception.Message)" 'WARN'
        }
        if (-not $exited) {
            # The engine must not continue writing to an uncertain scene,
            # but its stop button must survive a failed exit for retry.
            return (Set-UrgentRunStopFailed -Run $run -ChatId $chat)
        }
    }
    Clear-UrgentRunState
    Write-UrgentRunEnd -Run $run -Reason $Reason -UserId $UserId -ChatId $ChatId
    Write-BridgeLog "Urgent board run ended ($Reason) after $([int]$run.Step + 1) step(s)."
    # Said, and said on the message that was pressed: a board that simply
    # redrew read as a board that had not heard the button.
    if (-not $Quiet -and $ChatId -gt 0) { Show-UrgentBoardScreen -ChatId $ChatId -UserId $UserId -MessageId $MessageId -Notice (T 'urgp.stoppedByYou') }
    return $true
}

function Add-UrgentRunStep {
    <#
        A story added while the board is on air joins the end of the run.

        The run works from a plan and never reads the board again - the
        rule that keeps an edit from changing the line on air now - so a new
        story used to wait for the next run, and an operator typing it in
        during a live sequence watched it not appear. Appended as one more
        moment after the last, the way the plan would have placed it: the
        transition an exit-mode line costs, then its hold. Under the same
        ceiling the plan was cut to; over it, the story is refused with the
        reason.

        Returns the new step's number (1-based) or 0 when nothing was added.
    #>
    param([Parameter(Mandatory)]$Item)
    $run = $script:UrgentBoardRun
    if (-not $run -or [string](Get-JsonProp $run 'Scope') -eq 'selected') { return 0 }
    if (-not [bool](Get-UrgentProperty $Item 'Enabled' $true)) { return 0 }
    $steps = @($run.Steps)
    if ($steps.Count -lt 1) { return 0 }
    $defaults = Get-UrgentBoardDefaults -ModeOverride ([string](Get-JsonProp $run 'ModeOverride'))
    $timing = Get-UrgentEffectiveTiming -Item $Item -Defaults $defaults -FloorSeconds (Get-UrgentFloorSeconds)
    $last = $steps[-1]
    $transition = 0.0
    if ($timing.Mode -eq 'exit' -or [string](Get-JsonProp $last 'Mode') -eq 'auto_hide') { $transition = [math]::Max(0.0, (Get-UrgentTransitionSeconds)) }
    $at = [double]$run.ExitAtSeconds
    $exitAt = $at + $transition + [double]$timing.HoldSeconds
    $ceiling = Get-UrgentRunCeiling -Items @($Item)
    if ([double]$ceiling.Seconds -gt 0 -and $exitAt -gt [double]$ceiling.Seconds) {
        Write-BridgeLog "Urgent board: a story added mid-run was not appended; the run would reach $([int][math]::Ceiling($exitAt)) s past its $([int]$ceiling.Seconds) s ceiling."
        return 0
    }
    $run.Steps = @($steps + [pscustomobject]@{
        Step = $steps.Count
        Position = -1
        ItemId = [string](Get-UrgentProperty $Item 'Id' '')
        Text = [string](Get-UrgentProperty $Item 'Text' '')
        Title = [string](Get-UrgentProperty $Item 'Title' '')
        ExtraFields = Get-UrgentProperty $Item 'ExtraFields'
        Mode = $timing.Mode
        AtSeconds = [math]::Round($at, 3)
        TransitionSeconds = [math]::Round($transition, 3)
        VisibleAtSeconds = [math]::Round($at + $transition, 3)
        HoldSeconds = $timing.HoldSeconds
    })
    $run.ExitAtSeconds = [math]::Round($exitAt, 3)
    Save-UrgentRunState | Out-Null
    Write-BridgeLog "Urgent board: a story added mid-run joined the run as line $($steps.Count + 1); the run now ends at $([int][math]::Ceiling($exitAt)) s."
    return $steps.Count + 1
}

function Restore-UrgentBoardLine {
    <#
        The layer went empty in the middle of a run: put the current line
        back, once per line.

        Two runs on 2026-09-25 lost their layer 5 s and 43 s after the third
        line went up, with no client attached and nothing in Cinegy's own
        logs, and each time the board gave up and raised the external-change
        alarm. Whatever empties the layer, the operator started a sequence
        and wants it on air; so the line is re-shown with its own values and
        the run keeps its clock. Once per line only - a layer emptied twice
        during the same line belongs to whoever is clearing it, and the run
        ends as before.

        Returns the engine's id for the line put back, or '' when nothing
        was done and the caller should end the run.
    #>
    param([Parameter(Mandatory)][int]$Layer)
    $run = $script:UrgentBoardRun
    if (-not $run -or [bool](Get-JsonProp $run 'Paused') -or (Get-JsonProp $run 'PendingShow')) { return '' }
    $template = Get-UrgentTemplate
    if (-not $template -or [int]$template.Layer -ne $Layer) { return '' }
    $step = [int]$run.Step
    $healed = Get-JsonProp $run 'HealedStep'
    if ($null -ne $healed -and [int]$healed -eq $step) {
        Write-BridgeLog "Urgent board: layer $Layer went empty again during line $($step + 1); leaving it to whoever is clearing it." 'WARN'
        return ''
    }
    $run.HealedStep = $step
    $shown = Show-UrgentBoardScene -Template $template -Values (Get-UrgentItemVariables -Item @($run.Steps)[$step])
    if (-not $shown.Success) {
        Write-BridgeLog "Urgent board: layer $Layer went empty during line $($step + 1) and could not be put back: $([string](Get-JsonProp $shown 'Error'))" 'WARN'
        return ''
    }
    $status = Get-TitlerLayerStatus -AirServerAddress $config.AirServerAddress -AirChannelNumber $config.AirChannelNumber -Layer $Layer -TimeoutSec (Get-AirTimeout)
    if (-not $status.Success -or -not $status.IsOnAir) { return '' }
    Write-BridgeLog "Urgent board: layer $Layer went empty during line $($step + 1) of $(@($run.Steps).Count); the line was put back as item $($status.ActiveId)." 'WARN'
    return [string]$status.ActiveId
}

function Stop-UrgentBoardForLayer {
    <#
        The board's layer is being taken off air by something that is not this
        screen - the hide button, an exit, hide-all, a rollback.

        The run has to end with it, or it keeps writing lines into a scene
        nobody can see and then exits a layer that by then belongs to something
        else. The caller is already clearing the layer, so this does not exit
        again.
    #>
    param([Parameter(Mandatory)][int]$Layer)
    if (-not $script:UrgentBoardRun) { return $false }
    $template = Get-UrgentTemplate
    if (-not $template -or [int]$template.Layer -ne $Layer) { return $false }
    Write-BridgeLog "Urgent board run ended: layer $Layer was taken off air."
    return (Stop-UrgentBoardRun -Reason 'layer_cleared' -Quiet -NoExit)
}

function Stop-UrgentBoardForManualUrgent {
    <#
        A single urgent was pressed while the board was running.

        The older, simpler path wins: an operator reaching for the fixed button
        during a run is asking for that one line, now. The board stands down
        rather than fighting it for the same scene - and says so, because a
        table that stopped without a word reads as a table that finished.

        Skipped while the board's own opening SHOW is in flight: that SHOW
        carries this very key.
    #>
    param([long]$ChatId = 0, [long]$UserId = 0)
    if ($script:UrgentBoardStarting) { return $false }
    if (-not $script:UrgentBoardRun) { return $false }
    $chat = [long]$script:UrgentBoardRun.ChatId
    Stop-UrgentBoardRun -Reason 'manual_override' -Quiet -NoExit | Out-Null
    if ($chat -gt 0) {
        Send-TelegramMessage -ChatId $chat -Text (T 'urgp.stoppedBySingle')
    }
    Write-BridgeLog "Urgent board run stopped: a single urgent took the scene (user $UserId, chat $ChatId)."
    return $true
}

function Update-UrgentBoardRun {
    <#
        One step of the run, called from the tick.

        Each moment is absolute, measured from the start of the run, so a slow
        send delays its own line and none of the ones behind it. The tick is
        about a second apart - too coarse for a fade that lasts just over a
        second - so once a moment is close this waits out the remainder itself
        and sends on time. That blocks the bot for at most the pre-roll, once
        per line, which is the price of landing inside the window.

        The long poll is collapsed to one second while a run is live (see
        Get-EffectivePollTimeout); without that this would be called every
        thirty seconds and every window would be missed.
    #>
    if (-not $script:UrgentBoardRun) { return }
    $run = $script:UrgentBoardRun
    if ([bool](Get-JsonProp $run 'Paused')) { return }
    # A blank gap the station asked for, carried out here so the wait costs the
    # control loop nothing. Held before the step logic below, because during
    # the gap the next line's moment has usually already passed and the normal
    # path would step again over a layer that is deliberately empty.
    $pending = Get-JsonProp $run 'PendingShow'
    if ($pending) {
        if ((Get-UrgentElapsedSeconds) -lt [double]$pending.DueAt) { return }
        $run.PendingShow = $null
        $template = Get-UrgentTemplate
        if (-not $template) {
            Write-BridgeLog 'Urgent board: the scene vanished during the gap between lines.' 'WARN'
            Stop-UrgentBoardRun -Reason 'failed' -Quiet | Out-Null
            return
        }
        $shown = Show-UrgentBoardScene -Template $template -Values $pending.Values
        if (-not $shown.Success) {
            Write-BridgeLog "Urgent board could not return after the gap: $([string](Get-JsonProp $shown 'Error'))" 'WARN'
            Send-TelegramMessage -ChatId ([long]$run.ChatId) -Text (T 'urgp.stoppedNoReturn')
            Stop-UrgentBoardRun -Reason 'failed' -Quiet | Out-Null
            return
        }
        Save-UrgentRunState | Out-Null
        return
    }
    $steps = @($run.Steps)
    $index = [int]$run.Step
    $isLast = ($index -ge ($steps.Count - 1))
    $moment = if ($isLast) { [double]$run.ExitAtSeconds } else { [double]$steps[$index + 1].AtSeconds }
    # Sent early by the measured round trip, so it arrives on the moment rather
    # than after it.
    $target = $moment - ((Get-SettingInt 'UrgentSyncLeadMs' 120) / 1000.0)
    if ((Get-UrgentElapsedSeconds) -lt ($target - $script:UrgentPreRollSeconds)) { return }
    $remaining = $target - (Get-UrgentElapsedSeconds)
    if ($remaining -gt 0) {
        Start-Sleep -Milliseconds ([int][math]::Min(($script:UrgentPreRollSeconds * 1000), ($remaining * 1000)))
    }
    if ($isLast) {
        if (Stop-UrgentBoardRun -Reason 'finished' -Quiet) {
            Write-BridgeLog "Urgent board run finished after $($steps.Count) step(s)."
            if (Get-Setting 'UrgentBoardNotifyOnFinish') {
                Show-UrgentBoardScreen -ChatId ([long]$run.ChatId) -UserId ([long]$run.UserId) -Notice (T 'urgp.ended')
            }
        }
        return
    }
    $index++
    $step = $steps[$index]
    $hidePrevious = [string]$steps[$index - 1].Mode -eq 'auto_hide'
    $sent = Send-UrgentBoardStep -Step $step -ForceExit:$hidePrevious
    if (-not $sent.Success) {
        Write-BridgeLog "Urgent board step $($index + 1) failed: $([string]$sent.Error)" 'WARN'
        Send-TelegramMessage -ChatId ([long]$run.ChatId) -Text (T 'urgp.stoppedAtStep' $($index + 1) $([string]$sent.Error))
        Stop-UrgentBoardRun -Reason 'failed' -Quiet | Out-Null
        return
    }
    $script:UrgentBoardRun.Step = $index
    Save-UrgentRunState | Out-Null
}

function Send-UrgentBoardStep {
    <#
        One breaking line onto the scene, in the mode that line asked for.

        text  - the values are written into the scene that is already up. The
                picture is never cut, and on a looping scene the change lands
                inside the fade where nobody sees it happen.
        exit  - the scene plays its outro and comes back with the new line. The
                separation is the point: this is a different story, not the next
                sentence of the same one.

        The exit path deliberately does not go through Invoke-ShowTemplateResult
        a second time. That would re-run the whole SHOW pipeline - the live
        layer check, a second audit record, another rollback candidate - once
        per line, on a clock measured in tenths of a second. The run was
        authorised once, at its start; this is the same authorised graphic
        continuing.
    #>
    param([Parameter(Mandatory)]$Step, [switch]$ForceExit)
    $template = Get-UrgentTemplate
    if (-not $template) { return [pscustomobject]@{ Success = $false; Error = (T 'urgp.noTemplate') } }
    $values = Get-UrgentItemVariables -Item $Step
    if (-not $ForceExit -and [string]$Step.Mode -ne 'exit') {
        $posted = Send-PostboxValues -AirServerAddress $config.AirServerAddress -AirChannelNumber $config.AirChannelNumber `
            -Values $values -Types (Get-TemplateFieldTypeOverrides -Template $template) -TimeoutSec (Get-AirTimeout)
        if (Get-Setting 'LogAirXml') { Write-BridgeLog "Urgent board POSTBOX XML: $($posted.Xml)" }
        return $posted
    }
    $layer = [int]$template.Layer
    $exit = Exit-TitlerScene -AirServerAddress $config.AirServerAddress -AirChannelNumber $config.AirChannelNumber `
        -Layer $layer -TimeoutSec (Get-AirTimeout)
    if (-not $exit.Success) { return $exit }
    # The outro has to finish before the scene can be shown again, and the
    # scene itself says how long that is.
    $outro = 0.0
    $timing = Get-UrgentSceneTiming
    if ($timing) { $outro = [math]::Max(0.0, [double](Get-JsonProp $timing 'OutroSeconds')) }
    # A deliberate blank gap between stories, when the station asked for one.
    # Waited by the tick rather than here: an operator may set this to a
    # minute, and Start-Sleep would hold the whole control loop for it - the
    # auto-hide timers, the schedule, the heartbeat and every button press.
    $gap = [double](Get-SettingInt 'UrgentExitGapSeconds' 0)
    if ($gap -gt 0 -and $script:UrgentBoardRun) {
        $script:UrgentBoardRun.PendingShow = @{
            DueAt = (Get-UrgentElapsedSeconds) + $outro + $gap
            Values = $values
        }
        return [pscustomobject]@{ Success = $true; Error = ''; Deferred = $true }
    }
    if ($outro -gt 0) { Start-Sleep -Milliseconds ([int]($outro * 1000)) }
    return (Show-UrgentBoardScene -Template $template -Values $values)
}

function Show-UrgentBoardScene {
    <#
        Puts the breaking scene back up with this line's values.

        The HIDE first is the whole point, and its absence was the bug: a scene
        already loaded on the layer keeps running with the values it was
        started with, so showing it again re-ran the entrance and left the
        PREVIOUS line's text on screen. Every story after the first was the
        first story again, with an exit animation between them - which is
        exactly what an operator reported.

        EXIT_SCENE_LOOP is not enough on its own: it tells the scene to leave
        its loop and play the outro, but the item stays loaded on the layer.
        Invoke-ShowTemplateResult has cleared the layer before a re-show since
        ReshowClearsLayer was written, and says why in its own comment; this
        path bypasses that funnel deliberately and so never inherited it.
    #>
    param([Parameter(Mandatory)]$Template, [Parameter(Mandatory)]$Values)
    $layer = [int]$Template.Layer
    $types = Get-TemplateFieldTypeOverrides -Template $Template
    $defaultType = [string](Get-Setting 'AirVariableType')
    if ([string]::IsNullOrWhiteSpace($defaultType)) { $defaultType = 'Text' }
    $clear = Hide-TitlerTemplate -AirServerAddress $config.AirServerAddress -AirChannelNumber $config.AirChannelNumber `
        -Layer $layer -TimeoutSec (Get-AirTimeout)
    # Reported, not fatal: a failed clear is the exact condition under which
    # the show below puts the previous line back on air, so it has to be
    # findable in the log when somebody asks why a story repeated.
    if (-not $clear.Success) {
        Write-BridgeLog "Urgent board: could not clear layer $layer before the next line; the scene may keep its previous text: $([string]$clear.Error)" 'WARN'
    }
    # The layer is clear now, so the previous line is off screen; prime the
    # postbox with this line before its scene loads, or the scene comes up
    # wearing the previous line until the post-show write lands.
    Send-PreShowValues -Key $script:MojazUrgentKey -Variables $Values -Types $types
    $shown = Show-TitlerTemplate -AirServerAddress $config.AirServerAddress -AirChannelNumber $config.AirChannelNumber `
            -Layer $layer -TemplatePath ([string]$Template.Path) -Variables $Values -TimeoutSec (Get-AirTimeout) `
            -Device ([string](Get-JsonProp $Template 'Device')) -Types $types -DefaultType $defaultType
    # The same line the first SHOW writes, for every line after it. Two runs
    # today lost their layer 5 s and 43 s after the third line went up, with
    # nothing in Cinegy's own logs; the item the engine actually made - its
    # id and duration - was never written down for these re-shows.
    if ($shown.Success) {
        $newId = ''
        try {
            $status = Get-TitlerLayerStatus -AirServerAddress $config.AirServerAddress -AirChannelNumber $config.AirChannelNumber -Layer $layer -TimeoutSec (Get-AirTimeout)
            if ($status.Success) {
                $newId = [string](Get-JsonProp $status 'ActiveId')
                Write-BridgeLog "Urgent board line is up on layer $layer as item $newId; engine duration ""$([int](Get-JsonProp $status 'ActiveDurationSeconds'))s"", manual end $([bool](Get-JsonProp $status 'ActiveManualEnd'))"
            }
        }
        catch { Write-BridgeLog "Urgent board: could not read layer $layer after the line: $($_.Exception.Message)" 'DEBUG' }
        # The record follows the item the engine actually made, so the
        # watchdog and the post-show write below address this line, not the
        # first line's id from the start of the run.
        if ($newId -and $script:OnAir.ContainsKey($layer) -and
            [string](Get-JsonProp $script:OnAir[$layer] 'Key') -eq $script:MojazUrgentKey) {
            Set-JsonProp $script:OnAir[$layer] 'ActiveId' $newId
            $script:OnAirDirty = $true
        }
        # The same belt and braces the first SHOW gets: this scene honours the
        # postbox, not SHOW's variables, and the postbox is channel-wide state
        # that keeps the last values written. Re-shown without this, every
        # exit-mode line came up wearing the first line's text - which is what
        # "only the first story was shown" meant.
        if ((Get-Setting 'SetValuesAfterShow') -and $Values.Count -gt 0) {
            $script:PostShowQueue.Add(@{
                    At = (Get-Date).AddMilliseconds((Get-SettingInt 'PostShowDelayMs' 0)); Values = $Values; Types = $types
                    Layer = $layer; Key = $script:MojazUrgentKey; ActiveId = $newId
                })
        }
    }
    return $shown
}

function Restore-UrgentBoardRun {
    <#
        A run that was on air when the bridge stopped is not on air now.

        Three endings, the same three the bulletin has. The layer is no longer
        the board's - somebody dealt with it already - so the file is dropped.
        The run is past its end - the scene is sitting there with nobody to
        take it off - so it is ended properly. Otherwise it rejoins its own
        schedule, which the absolute moments make possible: elapsed time alone
        says which line is due.
    #>
    param([datetime]$Now = (Get-Date))
    $path = Get-UrgentRunFile
    if (-not (Test-Path -LiteralPath $path)) { return $false }
    $state = $null
    try { $state = Get-Content -LiteralPath $path -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop }
    catch {
        Write-BridgeLog "Could not read urgent-run.json: $($_.Exception.Message)" 'WARN'
        Clear-UrgentRunState
        return $false
    }
    Clear-UrgentRunState
    $startedAt = [datetime]::MinValue
    if (-not [datetime]::TryParse([string](Get-JsonProp $state 'StartedAt'), [ref]$startedAt)) { return $false }
    $template = Get-UrgentTemplate
    if (-not $template) { return $false }
    $layer = [int]$template.Layer
    if (-not $script:OnAir.ContainsKey($layer) -or
        [string](Get-JsonProp $script:OnAir[$layer] 'Key') -ne $script:MojazUrgentKey) {
        Write-BridgeLog 'An urgent board run was interrupted; its scene no longer owns the layer, so the run was dropped.'
        return $false
    }
    $paused = (Get-JsonProp $state 'Paused') -eq $true
    $elapsed = ($Now - $startedAt).TotalSeconds
    if ([int](Get-JsonProp $state 'SchemaVersion') -ge 2) {
        $savedAt = [datetime]::MinValue
        if (-not [datetime]::TryParse([string](Get-JsonProp $state 'SavedAt'), [ref]$savedAt)) { return $false }
        $elapsed = [double](Get-JsonProp $state 'ElapsedSeconds')
        if (-not $paused) { $elapsed += [math]::Max(0.0, ($Now - $savedAt).TotalSeconds) }
    }
    $steps = @(Get-JsonProp $state 'Steps')
    $exitAt = [double](Get-JsonProp $state 'ExitAtSeconds')
    if ($steps.Count -lt 1) { return $false }
    # V2 Step is the last successfully sent line. Downtime must not advance
    # it without a send; the next tick will deliver the first overdue line.
    $step = [int](Get-JsonProp $state 'Step')
    if ([int](Get-JsonProp $state 'SchemaVersion') -ge 2) {
        if ($step -lt 0 -or $step -ge $steps.Count) { return $false }
    }
    else {
        # Preserve the legacy wall-clock-only recovery contract.
        $step = 0
        for ($index = 0; $index -lt $steps.Count; $index++) {
            if ([double]$steps[$index].AtSeconds -le $elapsed) { $step = $index }
        }
    }
    $script:UrgentBoardRun = @{
        Step = $step
        ChatId = [long](Get-JsonProp $state 'ChatId')
        UserId = [long](Get-JsonProp $state 'UserId')
        MadarRunName = [string](Get-JsonProp $state 'MadarRunName')
        Clock = [System.Diagnostics.Stopwatch]::StartNew()
        # The stopwatch starts at zero now, so the elapsed time before the
        # restart is carried as an offset rather than pretended away.
        ClockOffset = [double]$elapsed
        Paused = $paused
        StopFailed = [bool](Get-JsonProp $state 'StopFailed')
        Steps = $steps
        ExitAtSeconds = $exitAt
        BoardRevision = [int](Get-JsonProp $state 'BoardRevision')
        Scope = [string](Get-JsonProp $state 'Scope')
        ModeOverride = [string](Get-JsonProp $state 'ModeOverride')
        Layer = Get-JsonProp $state 'Layer'
        StartedAt = $startedAt.ToString('o')
        Summary = [string](Get-JsonProp $state 'Summary')
        OperationId = [string](Get-JsonProp $state 'OperationId')
    }
    if ($paused) { $script:UrgentBoardRun.Clock.Reset() }
    Save-UrgentRunState | Out-Null
    if ($elapsed -ge $exitAt) {
        Write-BridgeLog 'An urgent board run outlived the restart; taking its scene off air.'
        Stop-UrgentBoardRun -Reason 'expired' -Quiet | Out-Null
        return $false
    }
    Write-BridgeLog "An urgent board run resumed after a restart at step $($step + 1) of $($steps.Count)."
    $restoreStatus = if ($paused) { (T 'urgp.stayedPaused') } else { (T 'urgp.resumed') }
    Send-AdminBroadcast -Text (T 'urgp.afterRestart' $restoreStatus $($step + 1) $($steps.Count)) | Out-Null
    return $true
}

function Test-UrgentRunControl {
    param([long]$ChatId, [long]$UserId)
    if (-not $script:UrgentBoardRun) { return $false }
    if ([bool](Get-JsonProp $script:UrgentBoardRun 'StopFailed')) {
        Send-TelegramMessage -ChatId $ChatId -Text (T 'urgp.exitUnsure')
        return $false
    }
    $template = Get-UrgentTemplate
    if (-not $template) { return $false }
    if (-not (Test-MaintenanceControl -ChatId $ChatId -UserId $UserId)) { return $false }
    $access = Test-TemplateAccess -Key $script:MojazUrgentKey -Layer ([int]$template.Layer) -ChatId $ChatId -UserId $UserId
    if (-not $access.Allowed) {
        Send-TelegramMessage -ChatId $ChatId -Text $access.Reason
        return $false
    }
    return $true
}

function Suspend-UrgentBoardRun {
    param([long]$ChatId, [long]$UserId = 0)
    if ($UserId -eq 0) { $UserId = $ChatId }
    if (-not (Test-UrgentRunControl -ChatId $ChatId -UserId $UserId)) { return $false }
    $script:UrgentBoardRun.Clock.Stop()
    $script:UrgentBoardRun.Paused = $true
    Save-UrgentRunState | Out-Null
    return $true
}

function Resume-UrgentBoardRun {
    param([long]$ChatId, [long]$UserId = 0)
    if ($UserId -eq 0) { $UserId = $ChatId }
    if (-not (Test-UrgentRunControl -ChatId $ChatId -UserId $UserId)) { return $false }
    $script:UrgentBoardRun.Paused = $false
    $script:UrgentBoardRun.Clock.Start()
    Save-UrgentRunState | Out-Null
    return $true
}

function Move-UrgentBoardNext {
    # Step means successfully displayed, never merely selected. Force a full
    # transition even when the next line normally uses the postbox.
    param([Parameter(Mandatory)][long]$ChatId, [long]$UserId = 0)
    if ($UserId -eq 0) { $UserId = $ChatId }
    if (-not (Test-UrgentRunControl -ChatId $ChatId -UserId $UserId)) { return $false }
    $run = $script:UrgentBoardRun
    $next = [int]$run.Step + 1
    if ($next -ge @($run.Steps).Count) {
        return (Stop-UrgentBoardRun -Reason 'skip_last' -ChatId $ChatId -UserId $UserId -Quiet)
    }
    $step = $run.Steps[$next]
    $sent = Send-UrgentBoardStep -Step $step -ForceExit
    if (-not $sent.Success) {
        Send-TelegramMessage -ChatId $ChatId -Text (T 'urgp.cannotAdvance')
        Stop-UrgentBoardRun -Reason 'skip_failed' -ChatId $ChatId -UserId $UserId -Quiet -NoExit | Out-Null
        return $false
    }
    $run.Step = $next
    $run.Clock.Restart()
    $run.ClockOffset = [double]$step.AtSeconds
    $run.Paused = $false
    Save-UrgentRunState | Out-Null
    Add-AuditEntry (T 'urgp.skipped' $(Format-UserAuditActor -UserId $UserId))
    return $true
}
