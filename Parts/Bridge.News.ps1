#requires -Version 7
<#
    Dot-sourced by TelegramBridge.ps1. NOT a module: these functions must
    share the bridge script's scope and $script: state.

    Declarations only - ordered initialization stays in TelegramBridge.ps1.
#>

function Get-NewsTickerConfiguredSnapshot {
    Get-NewsTickerSnapshot -Path ([string](Get-Setting 'NewsFilePath')) -Separator ([string](Get-Setting 'NewsItemSeparator')) `
        -MaxItemLength (Get-SettingInt 'NewsMaxItemLength' 1) -MaxItems (Get-SettingInt 'NewsMaxItems' 1)
}

function Save-NewsTickerDraft {
    param($Draft = $script:NewsTickerDraft)
    if (-not $Draft) { return $false }
    $temp = $null
    try {
        $json = $Draft | ConvertTo-Json -Depth 8
        $parent = Split-Path -Parent $script:newsDraftFile
        if (-not (Test-Path -LiteralPath $parent)) { [IO.Directory]::CreateDirectory($parent) | Out-Null }
        $temp = "$script:newsDraftFile.$([guid]::NewGuid().ToString('N')).tmp"
        [IO.File]::WriteAllText($temp, $json, [Text.UTF8Encoding]::new($true))
        [IO.File]::Move($temp, $script:newsDraftFile, $true)
        return $true
    } catch { Write-BridgeLog "Could not save news draft: $($_.Exception.Message)" 'ERROR'; return $false }
    finally { if ($temp) { Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue } }
}

function Copy-NewsTickerDraft {
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Draft)
    $copy = [ordered]@{}
    foreach ($key in $Draft.Keys) { $copy[$key] = $Draft[$key] }
    return $copy
}

function Get-NewsTickerDraftRevision {
    param([Parameter(Mandatory)]$Draft)
    # Legacy Telegram edits can change contents even without changing a date.
    $revision = [ordered]@{
        id = Get-JsonProp $Draft 'Id'; updatedAt = Get-JsonProp $Draft 'UpdatedAt'
        owner = Get-JsonProp $Draft 'OwnerUserId'; baseHash = Get-JsonProp $Draft 'BaseHash'
        scheduledAt = Get-JsonProp $Draft 'PublishAt'; items = @(Get-JsonProp $Draft 'Items')
    } | ConvertTo-Json -Compress
    return [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($revision)))
}

function Test-NewsTickerConfirmation {
    param([long]$UserId, [string]$Token)
    $draft = Get-NewsTickerDraft -UserId $UserId
    return $draft -and $Token -cmatch '^[A-F0-9]{20}$' -and (Get-NewsTickerDraftRevision -Draft $draft).Substring(0, 20) -ceq $Token
}

function Get-NewsTickerSharedRowKeys {
    param([System.Collections.IDictionary]$Draft, [string[]]$Items)
    $previous = [string[]]@(Get-JsonProp $Draft 'Items')
    $keys = @(Get-JsonProp $Draft 'WebRowKeys')
    foreach ($item in $Items) {
        $index = [Array]::IndexOf($previous, $item)
        # Identical headlines cannot safely carry identity through a move.
        if ($index -ge 0 -and $index -lt $keys.Count -and $keys[$index] -cmatch '^[a-f0-9]{32}$' -and
            $index -eq [Array]::LastIndexOf($previous, $item) -and
            [Array]::IndexOf($Items, $item) -eq [Array]::LastIndexOf($Items, $item)) {
            $keys[$index]
        }
        else { [guid]::NewGuid().ToString('N') }
    }
}

function Set-NewsTickerDraftItems {
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Draft, [string[]]$Items, [switch]$ClearSchedule,
        [string[]]$RowKeys)
    $candidate = Copy-NewsTickerDraft -Draft $Draft
    if (Get-JsonProp $candidate 'WebShareId') {
        $candidate.WebRowKeys = @(if ($RowKeys) { $RowKeys } else { Get-NewsTickerSharedRowKeys -Draft $Draft -Items $Items })
    }
    $candidate.Items = @($Items)
    $candidate.UpdatedAt = (Get-Date).ToString('o')
    if ($ClearSchedule) { Clear-NewsTickerScheduleFields -Draft $candidate }
    if (-not (Save-NewsTickerDraft -Draft $candidate)) { return $false }
    $script:NewsTickerDraft = $candidate
    return $true
}

function Import-NewsTickerDraft {
    if (-not (Test-Path -LiteralPath $script:newsDraftFile)) { return }
    try { $script:NewsTickerDraft = Get-Content -LiteralPath $script:newsDraftFile -Raw | ConvertFrom-Json -AsHashtable }
    catch { Write-BridgeLog "Could not load news draft: $($_.Exception.Message)" 'WARN'; $script:NewsTickerDraft = $null }
}

function Get-NewsTickerDraft { param([long]$UserId = 0)
    if (-not $script:NewsTickerDraft) { return $null }
    if ($UserId -and [long](Get-JsonProp $script:NewsTickerDraft 'OwnerUserId') -ne $UserId) { return $null }
    return $script:NewsTickerDraft
}

function Test-NewsTickerDraftOpen {
    <#
        Is this draft open to whoever edits next?

        An open draft is one its owner handed over on purpose: it keeps every
        item, and simply belongs to nobody until the next ✏️ adopts it.

        Marked by its own key rather than by OwnerUserId 0. A missing or
        unreadable owner also reads as 0, so that spelling made every draft
        whose owner could not be read look unlocked - a lock that fails open,
        which is worse than no lock because everyone believes there is one.
        An absent IsOpen means closed, so the failure goes the safe way.
    #>
    param($Draft)
    if (-not $Draft) { return $false }
    return [bool](Get-JsonProp $Draft 'IsOpen')
}

function Remove-NewsTickerDraft {
    param([switch]$RequireRemoved)
    if ($RequireRemoved) {
        try {
            if (Test-Path -LiteralPath $script:newsDraftFile -ErrorAction Stop) {
                Remove-Item -LiteralPath $script:newsDraftFile -Force -ErrorAction Stop
            }
        }
        catch { return $false }
        $script:NewsTickerDraft = $null
        return $true
    }
    $script:NewsTickerDraft = $null
    Remove-Item -LiteralPath $script:newsDraftFile -Force -ErrorAction SilentlyContinue
}

function Get-NewsLockReservation {
    <# The short hold that belongs to whoever just won a hand-over.

       A grant only ever emptied the draft slot and told the requester to press
       the start button. Between those two moments the slot was free to
       everyone, so five minutes of negotiation could be lost to whoever
       happened to tap first - including the owner who had just handed it over.
       Expiry is checked on read so nothing has to sweep it. #>
    if (-not $script:NewsLockGrant -and (Test-NewsTickerDraftOpen -Draft $script:NewsTickerDraft)) {
        $reserved = [long](Get-JsonProp $script:NewsTickerDraft 'ReservedForUserId')
        $until = Get-JsonProp $script:NewsTickerDraft 'ReservedUntil'
        $deadline = [datetimeoffset]::MinValue
        if ($reserved -gt 0 -and [datetimeoffset]::TryParse([string]$until, [ref]$deadline) -and $deadline -gt [datetimeoffset]::Now) {
            $script:NewsLockGrant = @{ UserId = $reserved; ExpiresAt = $deadline }
        }
    }
    if (-not $script:NewsLockGrant) { return $null }
    if ([datetimeoffset]::Now -ge [datetimeoffset]$script:NewsLockGrant.ExpiresAt) { $script:NewsLockGrant = $null; return $null }
    return $script:NewsLockGrant
}

function Set-NewsLockReservation {
    param([Parameter(Mandatory)][long]$UserId)
    $seconds = Get-SettingInt 'NewsLockGrantHoldSeconds' 0
    if ($seconds -le 0) { $script:NewsLockGrant = $null; return $null }
    $script:NewsLockGrant = @{ UserId = $UserId; ExpiresAt = (Get-Date).AddSeconds($seconds) }
    return $script:NewsLockGrant
}

function Clear-NewsLockReservation { $script:NewsLockGrant = $null }

function Start-NewsTickerDraft {
    param([long]$ChatId,[long]$UserId,[switch]$ShareOnWeb)
    $existing = $script:NewsTickerDraft
    if ($existing -and [long](Get-JsonProp $existing 'OwnerUserId') -eq $UserId) { return [pscustomobject]@{Success=$true;Draft=$existing;Error=''} }
    if ($existing -and -not (Test-NewsTickerDraftOpen -Draft $existing)) {
        return [pscustomobject]@{Success=$false;Draft=$null;Error=(T 'news.lockedBy' $(Format-UserAuditActor -UserId ([long](Get-JsonProp $existing 'OwnerUserId'))))}
    }
    # Past here the slot is this caller's to take: either it is empty, or it
    # holds a draft its owner opened to whoever comes next. The reservation is
    # checked for both, because a hand-over that reserved the slot must not be
    # won by whoever merely happened to be looking at their screen.
    $reservation = Get-NewsLockReservation
    if ($reservation -and [long]$reservation.UserId -ne $UserId) {
        $secondsLeft = [math]::Max(1, [int]([datetimeoffset]$reservation.ExpiresAt - [datetimeoffset]::Now).TotalSeconds)
        return [pscustomobject]@{Success=$false;Draft=$null;Error=(T 'news.lockHeldFor' $(Format-UserAuditActor -UserId ([long]$reservation.UserId)) $(Get-ArabicCountNoun -Count $secondsLeft -One 'ثانية' -Two 'ثانيتان' -Few 'ثوانٍ' -Many 'ثانية' -EnglishOne 'second' -EnglishMany 'seconds'))}
    }
    if ($existing) {
        # Adopted with its items. The outgoing editor chose to leave the list
        # behind rather than take it with them, so the next one continues it
        # instead of starting again from whatever is on air.
        $existing = Copy-NewsTickerDraft -Draft $existing
        $existing['OwnerUserId'] = $UserId
        $existing['OwnerChatId'] = $ChatId
        $existing['UpdatedAt'] = (Get-Date).ToString('o')
        foreach ($mark in 'IsOpen', 'HandedOverBy', 'HandedOverChatId', 'HandedOverAt', 'ReservedForUserId', 'ReservedUntil') {
            Remove-JsonProp -Object $existing -Name $mark
        }
        # The idle-expiry warning is addressed to an owner, and this draft has
        # a new one who has not had their window yet.
        Remove-JsonProp -Object $existing -Name 'WarnedAt'
        if ($ShareOnWeb) { Initialize-NewsTickerWebSharing -Draft $existing }
        if (-not (Save-NewsTickerDraft -Draft $existing)) { return [pscustomobject]@{Success=$false;Draft=$null;Error=(T 'news.draftSaveFailed')} }
        $script:NewsTickerDraft = $existing
        if ($reservation) { Clear-NewsLockReservation }
        Add-AuditEntry (T 'news.adoptedOpenDraft' $(Format-UserAuditActor -UserId $UserId) $(Get-ArabicCountNoun -Count (@($existing.Items).Count) -One 'خبر' -Two 'خبران' -Few 'أخبار' -Many 'خبرًا' -EnglishOne 'headline' -EnglishMany 'headlines'))
        return [pscustomobject]@{Success=$true;Draft=$existing;Error=''}
    }
    $snapshot = Get-NewsTickerConfiguredSnapshot
    if (-not $snapshot.Success) { return [pscustomobject]@{Success=$false;Draft=$null;Error=$snapshot.Error} }
    $candidate = [ordered]@{ Id=[guid]::NewGuid().ToString('N');OwnerUserId=$UserId;OwnerChatId=$ChatId;CreatedAt=(Get-Date).ToString('o');UpdatedAt=(Get-Date).ToString('o');BaseHash=$snapshot.Hash;Items=@($snapshot.Items) }
    if ($ShareOnWeb) { Initialize-NewsTickerWebSharing -Draft $candidate }
    if (-not (Save-NewsTickerDraft -Draft $candidate)) { return [pscustomobject]@{Success=$false;Draft=$null;Error=(T 'news.draftSaveFailed')} }
    $script:NewsTickerDraft = $candidate
    if ($reservation) { Clear-NewsLockReservation }
    return [pscustomobject]@{Success=$true;Draft=$script:NewsTickerDraft;Error=''}
}

function Resume-ExpiredNewsDraft {
    <#
        D3: reopen an expired news draft with its items. Only its owner's
        button reaches here (the stash is keyed by OwnerChatId), and only
        when no draft is active - taking over somebody else's live draft
        would be theft, not resume. The base hash is re-taken from the live
        file: the world moved while this draft sat idle, and publishing
        refuses on a changed base exactly for that reason. Lands on the
        management screen, never straight to publish.
    #>
    param([long]$ChatId, [long]$UserId)
    $saved = $script:ExpiredNewsDraft
    if (-not $saved -or [long](Get-JsonProp $saved 'OwnerChatId') -ne $ChatId) {
        Send-TelegramMessage -ChatId $ChatId -Text (T 'news.noResumableDraft') -ReplyMarkup (Get-MainMenuKeyboard -ChatId $ChatId -UserId $UserId)
        return
    }
    if ($script:NewsTickerDraft) {
        Send-TelegramMessage -ChatId $ChatId -Text (T 'news.draftActive') -ReplyMarkup (Get-MainMenuKeyboard -ChatId $ChatId -UserId $UserId)
        return
    }
    $snapshot = Get-NewsTickerConfiguredSnapshot
    if (-not $snapshot.Success) {
        Send-TelegramMessage -ChatId $ChatId -Text (T 'news.resumeFailed' $($snapshot.Error)) -ReplyMarkup (Get-MainMenuKeyboard -ChatId $ChatId -UserId $UserId)
        return
    }
    $script:ExpiredNewsDraft = $null
    $script:NewsTickerDraft = [ordered]@{
        Id = [guid]::NewGuid().ToString('N'); OwnerUserId = $UserId; OwnerChatId = $ChatId
        CreatedAt = (Get-Date).ToString('o'); UpdatedAt = (Get-Date).ToString('o')
        BaseHash = $snapshot.Hash; Items = @(@($saved.Items) | ForEach-Object { [string]$_ })
    }
    Save-NewsTickerDraft | Out-Null
    Add-AuditEntry (T 'news.resumedExpiredAudit' $(@($saved.Items).Count) $(Format-UserAuditActor -UserId $UserId))
    Show-NewsTickerManagementScreen -ChatId $ChatId -UserId $UserId
}

function Initialize-NewsTickerWebSharing {
    param([System.Collections.IDictionary]$Draft)
    $Draft['WebShareId'] = [guid]::NewGuid().ToString('N')
    $Draft['WebRowKeys'] = @(Get-NewsTickerSharedRowKeys -Draft $Draft -Items ([string[]]@(Get-JsonProp $Draft 'Items')))
}

function Enable-NewsTickerWebSharing {
    param([long]$UserId)
    $draft = Get-NewsTickerDraft -UserId $UserId
    if (-not $draft -or (Test-NewsTickerDraftOpen -Draft $draft)) { return $false }
    if (Get-JsonProp $draft 'WebShareId') { return $true }
    $candidate = Copy-NewsTickerDraft -Draft $draft
    Initialize-NewsTickerWebSharing -Draft $candidate
    $candidate.UpdatedAt = (Get-Date).ToString('o')
    if (-not (Save-NewsTickerDraft -Draft $candidate)) { return $false }
    $script:NewsTickerDraft = $candidate
    Add-AuditEntry "Web ticker draft shared by $(Format-UserAuditActor -UserId $UserId)"
    return $true
}

function Add-NewsTickerDraftItem {
    param([long]$UserId, [string]$Text, $Draft = (Get-NewsTickerDraft -UserId $UserId), [switch]$SkipDuplicate, [int]$BeforeIndex = -1)
    if (-not $Draft) { return $false }
    $parsed = ConvertFrom-NewsTickerText -Text $Text -Separator ([string](Get-Setting 'NewsItemSeparator')) -MaxItemLength (Get-SettingInt 'NewsMaxItemLength' 1) -MaxItems 1
    if (-not $parsed.Success -or @($parsed.Items).Count -ne 1) { return $false }
    if ($SkipDuplicate -and [Array]::IndexOf([string[]]@($Draft.Items), [string]$parsed.Items[0]) -ge 0) { return $true }
    if ($BeforeIndex -ge 0) {
        $ordered = [System.Collections.Generic.List[string]]::new([string[]]@($Draft.Items))
        if ($BeforeIndex -ge $ordered.Count) { return $false }
        $keys = [string[]]@(Get-JsonProp $Draft 'WebRowKeys' | Where-Object { $null -ne $_ })
        $ordered.Insert($BeforeIndex, $parsed.Items[0])
        if ($keys.Count -eq $ordered.Count - 1) {
            $orderedKeys = [System.Collections.Generic.List[string]]::new($keys)
            $orderedKeys.Insert($BeforeIndex, [guid]::NewGuid().ToString('N'))
            $keys = $orderedKeys.ToArray()
        }
        else { $keys = @() }
        return (Set-NewsTickerDraftItems -Draft $Draft -Items $ordered.ToArray() -RowKeys $keys)
    }
    # Newest first, because that is what a ticker is for: the item just typed
    # is the one that matters, and appending buried it behind however many
    # older items the draft already held. NewNewsItemAtTop turns it back into
    # an append for a rundown that is ordered by hand.
    $items = if (Get-Setting 'NewNewsItemAtTop') { @($parsed.Items) + @($draft.Items) }
    else { @($draft.Items) + @($parsed.Items) }
    return (Set-NewsTickerDraftItems -Draft $draft -Items $items)
}

function Update-NewsTickerDraftItem { param([long]$UserId,[int]$Index,[string]$Text,$Draft = (Get-NewsTickerDraft -UserId $UserId))
    if (-not $draft -or $Index -lt 0 -or $Index -ge @($draft.Items).Count) { return $false }
    $parsed = ConvertFrom-NewsTickerText -Text $Text -Separator ([string](Get-Setting 'NewsItemSeparator')) -MaxItemLength (Get-SettingInt 'NewsMaxItemLength' 1) -MaxItems 1
    if (-not $parsed.Success -or @($parsed.Items).Count -ne 1) { return $false }
    $items = @($draft.Items | ForEach-Object { [string]$_ })
    $items[$Index] = $parsed.Items[0]
    return (Set-NewsTickerDraftItems -Draft $draft -Items $items)
}

function Test-NewsTickerDeleteAccess {
    param([long]$ChatId, [long]$UserId)
    return (Test-Admin -ChatId $ChatId -UserId $UserId) -or (Get-Setting 'AllowOperatorsDeleteNews')
}

function Remove-NewsTickerDraftItem { param([long]$ChatId,[long]$UserId,[int]$Index)
    $draft = Get-NewsTickerDraft -UserId $UserId
    if (-not $draft -or $Index -lt 0 -or $Index -ge @($draft.Items).Count) { return $false }
    if (-not (Test-NewsTickerDeleteAccess -ChatId $ChatId -UserId $UserId)) { return $false }
    $items = [Collections.Generic.List[string]]::new()
    @($draft.Items) | ForEach-Object { $items.Add([string]$_) }
    $items.RemoveAt($Index)
    return (Set-NewsTickerDraftItems -Draft $draft -Items $items.ToArray())
}

function Move-NewsTickerDraftItem { param([long]$UserId,[int]$Index,[int]$Delta)
    return (Set-NewsTickerDraftItemPosition -UserId $UserId -Index $Index -Destination ($Index + $Delta))
}

function Set-NewsTickerDraftItemPosition {
    param([long]$UserId, [int]$Index, [int]$Destination)
    $draft = Get-NewsTickerDraft -UserId $UserId
    if (-not $draft) { return $false }
    $items = [Collections.Generic.List[string]]::new([string[]]@($draft.Items))
    if ($Index -lt 0 -or $Destination -lt 0 -or $Index -ge $items.Count -or $Destination -ge $items.Count) { return $false }
    if ($Index -eq $Destination) { return $true }
    $headline = $items[$Index]
    $items.RemoveAt($Index)
    $items.Insert($Destination, $headline)
    return (Set-NewsTickerDraftItems -Draft $draft -Items $items.ToArray())
}

function Import-NewsTickerTextToDraft { param([long]$UserId,[string]$Text,[ValidateSet('replace','append')][string]$Mode='replace')
    $draft=Get-NewsTickerDraft -UserId $UserId; if (-not $draft) { return [pscustomobject]@{Success=$false;Error=(T 'news.noDraftOfYours')} }
    $parsed=ConvertFrom-NewsTickerText -Text $Text -Separator ([string](Get-Setting 'NewsItemSeparator')) -MaxItemLength (Get-SettingInt 'NewsMaxItemLength' 1) -MaxItems (Get-SettingInt 'NewsMaxItems' 1)
    if (-not $parsed.Success) { return [pscustomobject]@{Success=$false;Error=($parsed.Errors -join ' ')} }
    $items = if ($Mode -eq 'append') { @($draft.Items)+@($parsed.Items) } else { @($parsed.Items) }
    $validated=ConvertFrom-NewsTickerText -Text (ConvertTo-NewsTickerText -Items $items -Separator ([string](Get-Setting 'NewsItemSeparator'))) -Separator ([string](Get-Setting 'NewsItemSeparator')) -MaxItemLength (Get-SettingInt 'NewsMaxItemLength' 1) -MaxItems (Get-SettingInt 'NewsMaxItems' 1)
    if (-not $validated.Success) { return [pscustomobject]@{Success=$false;Error=($validated.Errors -join ' ')} }
    if (-not (Set-NewsTickerDraftItems -Draft $draft -Items $validated.Items)) {
        return [pscustomobject]@{Success=$false;Error=(T 'news.draftSaveFailed')}
    }
    return [pscustomobject]@{Success=$true;Count=$validated.Items.Count;Error=''}
}

function Test-NewsTickerClearAccess {
    param([long]$ChatId, [long]$UserId)
    return (Test-Admin -ChatId $ChatId -UserId $UserId) -or [bool](Get-Setting 'AllowOperatorsClearAllNews')
}

function Clear-NewsTickerDraftItems {
    param([long]$ChatId, [long]$UserId)
    $draft = Get-NewsTickerDraft -UserId $UserId
    if (-not $draft -or -not (Test-NewsTickerClearAccess -ChatId $ChatId -UserId $UserId)) { return $false }
    return (Set-NewsTickerDraftItems -Draft $draft -Items @() -ClearSchedule)
}

function Test-NewsSheetWriteConfigured {
    <# Write-back lives in config.json rather than in Settings, next to
       BotToken. The URL and its token together are the permission to rewrite
       the sheet, and Invoke-SettingsExport only ever writes the keys the
       bridge declares in DefaultSettings, so keeping them out of Settings is
       what keeps them out of an exported file forwarded into a chat. #>
    return -not [string]::IsNullOrWhiteSpace([string](Get-JsonProp $config 'NewsSheetWriteUrl'))
}

function Save-NewsSheetItems {
    <# Writes the published ticker back to the sheet, so the sheet stays the
       readable record even when the editing happened in Telegram.

       Posted to a Google Apps Script web app rather than the Sheets API on
       purpose: the API needs OAuth or a service-account key and RS256 JWT
       signing, none of which PowerShell does without dragging in a library.
       A deployed script is one HTTPS POST with a shared secret. #>
    param([AllowNull()][string[]]$Items = @())
    if (-not (Test-NewsSheetWriteConfigured)) {
        return [pscustomobject]@{ Success = $false; Attempted = $false; Error = '' }
    }
    $url = [string](Get-JsonProp $config 'NewsSheetWriteUrl')
    if ($url -notmatch '^https://') {
        return [pscustomobject]@{ Success = $false; Attempted = $false; Error = (T 'news.writeUrlHttps') }
    }
    $payload = @{
        token = [string](Get-JsonProp $config 'NewsSheetWriteToken')
        items = @($Items | ForEach-Object { [string]$_ })
    } | ConvertTo-Json -Depth 4 -Compress
    try {
        $response = Invoke-WebRequest -Uri $url -Method Post -Body $payload `
            -ContentType 'application/json; charset=utf-8' `
            -TimeoutSec (Get-SettingInt 'NewsSheetTimeoutSeconds' 1) `
            -MaximumRedirection 5 -UseBasicParsing -ErrorAction Stop
        # Apps Script answers 200 for a rejected token too, so the body is the
        # only honest signal that the write actually happened.
        $body = [string]$response.Content
        if ($body -notmatch '"ok"\s*:\s*true') {
            return [pscustomobject]@{ Success = $false; Attempted = $true; Error = (T 'news.sheetRefusedWrite' $(Protect-SensitiveText $body)) }
        }
        return [pscustomobject]@{ Success = $true; Attempted = $true; Error = '' }
    }
    catch {
        return [pscustomobject]@{ Success = $false; Attempted = $true; Error = $_.Exception.Message }
    }
}

function Publish-NewsTickerDraft { param([long]$UserId, [ValidateSet('draft', 'scheduled')][string]$Source = 'draft', [string[]]$RebasedItems, [AllowEmptyString()][string]$RebasedHash)
    $draft = Get-NewsTickerDraft -UserId $UserId
    # Carries Conflict so every caller can branch on it uniformly; without it
    # $result.Conflict throws under StrictMode on this path.
    if (-not $draft) { return [pscustomobject]@{Success=$false;Conflict=$false;Error=(T 'news.noDraftOfYours')} }
    $items = @($draft.Items)
    $baseHash = [string]$draft.BaseHash
    if ($PSBoundParameters.ContainsKey('RebasedHash')) {
        $items = @($RebasedItems)
        $baseHash = $RebasedHash
    }
    $result = Publish-NewsTickerFile -Path ([string](Get-Setting 'NewsFilePath')) -Items $items -ExpectedHash $baseHash -Separator ([string](Get-Setting 'NewsItemSeparator')) -BackupDirectory $script:newsBackupDirectory -BackupKeepFiles (Get-SettingInt 'NewsBackupKeepFiles' 1) -MaxItemLength (Get-SettingInt 'NewsMaxItemLength' 1) -MaxItems (Get-SettingInt 'NewsMaxItems' 1)
    if ($result.Success) {
        Add-AuditEntry (T 'news.publishedAudit' $(Format-UserAuditActor -UserId $UserId) $items.Count)
        Write-NewsPublishRecord -UserId $UserId -ItemCount $items.Count -Source $Source
        # Mirror to the sheet after the ticker is safely on air, never before.
        # A sheet that refuses the write must not undo a publish that already
        # succeeded, so this reports and rolls nothing back.
        $mirror = Save-NewsSheetItems -Items $items
        $result | Add-Member -NotePropertyName 'SheetAttempted' -NotePropertyValue ([bool]$mirror.Attempted) -Force
        $result | Add-Member -NotePropertyName 'SheetSaved' -NotePropertyValue ([bool]$mirror.Success) -Force
        $result | Add-Member -NotePropertyName 'SheetError' -NotePropertyValue ([string]$mirror.Error) -Force
        if ($mirror.Attempted -and -not $mirror.Success) {
            Write-BridgeLog "News published but the sheet write-back failed: $($mirror.Error)" 'WARN'
        }
        Send-NewsPublishNotice -UserId $UserId -ItemCount $items.Count -Source $Source -Draft $draft
        Remove-NewsTickerDraft
    }

    return $result
}

function Get-NewsPublishNoticeAudience {
    param([long]$PublisherUserId)
    $scope = [string](Get-Setting 'NewsPublishNotifyScope')
    if ($scope -eq 'none') { return @() }
    $admins = @(Get-AdminNotifyIds | ForEach-Object { [long]$_ })
    $audience = if ($scope -eq 'all') {
        @($admins + @(@(Get-JsonProp $config 'AllowedChatIds') | ForEach-Object { [long]$_ }))
    }
    elseif ($scope -eq 'admins') {
        $admins
    }
    else {
        @($admins + [long]$PublisherUserId)
    }
    return @($audience | Where-Object { $_ -gt 0 } | Sort-Object -Unique)
}

function Send-NewsPublishNotice {
    param([Parameter(Mandatory)][long]$UserId, [Parameter(Mandatory)][int]$ItemCount,
        [ValidateSet('draft','scheduled')][string]$Source = 'draft', $Draft)
    $scheduled = $Source -eq 'scheduled'
    $name = if (-not $scheduled) { Get-WebIntegrationOperatorName -Actor $UserId }
        elseif ((Get-NewsPublishAt -Draft $Draft) -and (Get-JsonProp $Draft 'PublishOperatorId') -eq $UserId) {
            [string](Get-JsonProp $Draft 'PublishOperatorName')
        }
    if ($scheduled -and $name) {
        $text = (T 'news.publishedScheduled' $ItemCount) + "`n" + (Format-MadarOperatorNotice -Name $name -Role scheduled -PlainText)
    }
    else {
        $actor = if ($name) { $name } else { Get-UserDisplayName -UserId $UserId }
        $text = (T 'news.publishedByHand' ${actor} $ItemCount)
    }
    foreach ($chat in @(Get-NewsPublishNoticeAudience -PublisherUserId $UserId)) {
        # The publisher already receives the detailed success result; avoid
        # sending the same event twice while retaining the setting's audience.
        if ([long]$chat -ne $UserId) {
            Send-TelegramMessage -ChatId ([long]$chat) -Text $text -Cause 'news-publish-manual'
        }
    }
}

function Write-NewsPublishRecord {
    <# A structured sibling to the human audit line above. The reports screen
       needs a count per day per operator, and parsing that back out of an
       Arabic sentence would break the first time someone rewords it. #>
    param([Parameter(Mandatory)][long]$UserId, [Parameter(Mandatory)][int]$ItemCount,
        [ValidateSet('draft', 'sheet', 'auto', 'scheduled')][string]$Source = 'draft')
    Write-AuditRecord -OperationId "news-$([guid]::NewGuid().ToString('N'))" -EventName news_publish `
        -Result success -UserId $UserId -Action PUBLISH -Count $ItemCount `
        -Message (T 'news.publishTicker')
    # And to the execution log, which the ticker screen's button opens. Only
    # the automatic sheet sync wrote there, so on a station that publishes by
    # hand - this one, with NewsSheetSyncMode manual - the button always said
    # nothing had run. Every publish passes through here, so it is recorded
    # once, from here, however it was made.
    $counted = Get-ArabicCountNoun -Count $ItemCount -One 'خبر' -Two 'خبران' -Few 'أخبار' -Many 'خبرًا' -EnglishOne 'headline' -EnglishMany 'headlines'
    $label = switch ($Source) {
        'auto' { (T 'tick.sheetSync' $counted) }
        'sheet' { (T 'news.execSheet' $counted) }
        'scheduled' { (T 'news.execScheduled' $counted) }
        default { (T 'news.execDraft' $counted) }
    }
    Write-BridgeExecutionRecord -Kind 'news' -Result 'success' -Label $label | Out-Null
}

function Resolve-NewsPublishConflict {
    <#
        Rebases a draft onto the ticker file as it is now.

        Another system writes this file too, so a conflict is the normal case
        rather than an accident, and refusing forever would make the bot
        useless for the ticker. What must not happen is a silent overwrite of
        the other writer's work - so this is only ever reached by an explicit
        choice, and it says exactly what will be dropped or kept.

        Mode 'replace' publishes the draft's items over whatever is there.
        Mode 'append' keeps the current live items and adds the draft's after
        them, which is what an operator adding a breaking line actually wants.
    #>
    param(
        [Parameter(Mandatory)][long]$UserId,
        [Parameter(Mandatory)][ValidateSet('replace', 'append')][string]$Mode,
        [AllowEmptyString()][string]$ExpectedHash
    )
    $draft = Get-NewsTickerDraft -UserId $UserId
    if (-not $draft) { return [pscustomobject]@{Success=$false;Conflict=$false;Error=(T 'news.noDraftOfYours')} }

    $live = Get-NewsTickerConfiguredSnapshot
    if (-not $live.Success) { return [pscustomobject]@{Success=$false;Conflict=$false;Error=$live.Error} }
    if ($PSBoundParameters.ContainsKey('ExpectedHash') -and $ExpectedHash -cne [string]$live.Hash) {
        return [pscustomobject]@{Success=$false;Conflict=$true;Error=''}
    }

    $items = if ($Mode -eq 'append') { @($live.Items) + @($draft.Items) } else { @($draft.Items) }
    # The checked candidate goes straight to the publisher. If another write
    # wins, the editor keeps the original draft and can review both again.
    Write-BridgeLog "User $UserId attempted news conflict resolution ($Mode, $(@($items).Count) item(s))" 'WARN'
    return (Publish-NewsTickerDraft -UserId $UserId -RebasedItems $items -RebasedHash ([string]$live.Hash))
}

function Save-NewsLockRequest {
    <# Persists the pending hand-over request beside the draft. The request
       used to live only in memory while the draft it is about survives
       restarts on disk: a restart inside the answer window killed the
       request silently, and the requester who was promised an automatic
       grant waited on nothing. No state, no file. #>
    if ([string]::IsNullOrWhiteSpace($script:newsLockRequestFile)) { return $false }
    try {
        if (-not $script:NewsLockRequest) {
            [IO.File]::Delete($script:newsLockRequestFile)
            return $true
        }
        $json = $script:NewsLockRequest | ConvertTo-Json -Depth 8
        $parent = Split-Path -Parent $script:newsLockRequestFile
        if (-not (Test-Path -LiteralPath $parent)) { [IO.Directory]::CreateDirectory($parent) | Out-Null }
        $temp = "$script:newsLockRequestFile.$([guid]::NewGuid().ToString('N')).tmp"
        [IO.File]::WriteAllText($temp, $json, [Text.UTF8Encoding]::new($true))
        [IO.File]::Move($temp, $script:newsLockRequestFile, $true)
        return $true
    } catch { Write-BridgeLog "Could not save news lock request: $($_.Exception.Message)" 'ERROR'; return $false }
}

function Import-NewsLockRequest {
    <# Restores a request that outlived a restart. An already-expired window
       is kept, not discarded: the next tick grants it, because silence
       across a restart is still silence. A file that is not a request is
       discarded — a corrupt hand-over must not block the ticker. #>
    if ([string]::IsNullOrWhiteSpace($script:newsLockRequestFile)) { return }
    if (-not (Test-Path -LiteralPath $script:newsLockRequestFile)) { return }
    try {
        $read = Get-Content -LiteralPath $script:newsLockRequestFile -Raw | ConvertFrom-Json -AsHashtable
        if (-not $read -or -not $read.ContainsKey('RequesterUserId') -or -not $read.ContainsKey('OwnerUserId') -or -not $read.ContainsKey('RequestedAt')) {
            throw 'not a lock request'
        }
        $stamp = [datetime]$read['RequestedAt']
        $requestId = [string](Get-JsonProp $read 'Id')
        if ($requestId -cnotmatch '^[a-f0-9]{32}$') {
            # The old Telegram buttons cannot answer a tokenized request.
            $script:NewsLockRequest = $null
            Save-NewsLockRequest | Out-Null
            Write-BridgeLog 'Retired a legacy ticker lock request; the requester can send a new one.' 'WARN'
            return
        }
        $script:NewsLockRequest = @{
            RequesterUserId = [long]$read['RequesterUserId']; RequesterChatId = [long](Get-JsonProp $read 'RequesterChatId')
            OwnerUserId = [long]$read['OwnerUserId']; OwnerChatId = [long](Get-JsonProp $read 'OwnerChatId')
            DraftId = [string](Get-JsonProp $read 'DraftId')
            Id = $requestId
            PreserveDraft = [bool](Get-JsonProp $read 'PreserveDraft')
            AutoGrantSuspended = [bool](Get-JsonProp $read 'AutoGrantSuspended')
            RequestedAt = $stamp
        }
        Write-BridgeLog "Restored a pending news lock request from $($read['RequesterUserId']) (requested $stamp)"
    } catch { Write-BridgeLog "Could not load news lock request: $($_.Exception.Message)" 'WARN'; $script:NewsLockRequest = $null }
}

function Request-NewsLockRelease {
    <#
        Asks the current draft owner to hand the ticker over, and takes it if
        they do not answer in time.

        Without this the only way past someone else's draft was an
        administrator forcing it, which is the wrong tool: the usual case is
        an operator who went home with a draft open, and the person who needs
        the ticker now is another operator, not an admin. A silent grab would
        be worse - the owner may be mid-edit - so they get a window to say no,
        and only silence hands it over.
    #>
    param([Parameter(Mandatory)][long]$ChatId, [Parameter(Mandatory)][long]$UserId, [switch]$FromWeb)
    $draft = Get-NewsTickerDraft
    if (-not $draft) { return $false }
    if ([long]$draft.OwnerUserId -eq $UserId) { return $false }
    if (Test-NewsTickerDraftOpen -Draft $draft) {
        # There is nobody left to ask, and a request against an owner of 0
        # would sit until it auto-granted a lock that was never held.
        Send-TelegramMessage -ChatId $ChatId -Text (T 'news.draftAlreadyOpen') -ReplyMarkup (Get-NewsTickerManagementKeyboard -ChatId $ChatId -UserId $UserId)
        return $false
    }
    # Web-only owners reply in the ticker panel. A legacy draft with no
    # identity cannot safely be bound to a timed handover.
    $webOwner = Test-WebOnlyUserId -UserId ([long](Get-JsonProp $draft 'OwnerUserId'))
    if (-not $FromWeb -and $webOwner -and [string]::IsNullOrWhiteSpace([string](Get-JsonProp $draft 'Id'))) {
        Send-TelegramMessage -ChatId $ChatId -Text (T 'news.webEditorHandover')
        return $false
    }

    $minutes = [math]::Max(1, (Get-SettingInt 'NewsLockRequestMinutes' 1))
    $existing = $script:NewsLockRequest
    if ($existing -and -not (Test-NewsLockRequestDraft -Request $existing -Draft $draft)) {
        $script:NewsLockRequest = $null
        Save-NewsLockRequest | Out-Null
        $existing = $null
    }
    if ($existing) {
        if ($FromWeb) { return [long]$existing.RequesterUserId -eq $UserId }
        if ([long]$existing.RequesterUserId -ne $UserId) {
            Send-TelegramMessage -ChatId $ChatId -Text (T 'news.unlockPending' $(Get-UserDisplayName -UserId ([long]$existing.RequesterUserId))) -ReplyMarkup (Get-NewsTickerManagementKeyboard -ChatId $ChatId -UserId $UserId)
            return $false
        }
        # The same requester tapping again used to overwrite the record with a
        # fresh RequestedAt. That pushed the auto-grant back by the full window
        # on every tap, so an impatient operator could wait forever while the
        # owner collected a new ping each time. A repeat tap now only reports
        # how long is left.
        $secondsLeft = [math]::Max(0, [int]([math]::Ceiling(($minutes * 60) - ((Get-Date) - [datetime]$existing.RequestedAt).TotalSeconds)))
        Send-TelegramMessage -ChatId $ChatId -Text (T 'news.yourRequestPending' $(Get-ArabicCountNoun -Count $secondsLeft -One 'ثانية' -Two 'ثانيتان' -Few 'ثوانٍ' -Many 'ثانية' -EnglishOne 'second' -EnglishMany 'seconds')) -ReplyMarkup (Get-NewsTickerManagementKeyboard -ChatId $ChatId -UserId $UserId)
        return $false
    }

    $preserveDraft = $FromWeb -or $webOwner -or [bool](Get-JsonProp $draft 'WebShareId')
    $script:NewsLockRequest = @{
        RequesterUserId = $UserId; RequesterChatId = $ChatId
        OwnerUserId = [long]$draft.OwnerUserId; OwnerChatId = [long]$draft.OwnerChatId
        DraftId = [string](Get-JsonProp $draft 'Id')
        Id = [guid]::NewGuid().ToString('N')
        PreserveDraft = [bool]$preserveDraft
        RequestedAt = (Get-Date)
    }
    # The auto-grant promise below only holds if the request survives a
    # restart - that is the whole reason this file exists. If the write
    # failed, say so rather than promising something the disk did not accept.
    $requestPersisted = [bool](Save-NewsLockRequest)
    if ($preserveDraft -and -not $requestPersisted) {
        $script:NewsLockRequest = $null
        if (-not $FromWeb) { Send-TelegramMessage -ChatId $ChatId -Text (T 'news.handoverSaveFailed') }
        return $false
    }
    Write-BridgeLog "User $UserId requested the news lock from $($draft.OwnerUserId) (auto-grant in $minutes min)"
    Add-AuditEntry (T 'news.unlockRequestAudit' $(Get-UserDisplayName -UserId ([long]$draft.OwnerUserId)) $(Format-UserAuditActor -UserId $UserId))

    if ([long]$draft.OwnerChatId -gt 0 -and -not $webOwner) {
        $promptKey = if ($script:NewsLockRequest.PreserveDraft) { 'news.unlockAskPreserved' } else { 'news.unlockAsk' }
        Send-TelegramMessage -ChatId ([long]$draft.OwnerChatId) `
            -Text (T $promptKey $(Get-UserDisplayName -UserId $UserId) $(Get-ArabicCountNoun -Count $minutes -One 'دقيقة' -Two 'دقيقتان' -Few 'دقائق' -Many 'دقيقة' -EnglishOne 'minute' -EnglishMany 'minutes')) `
            -ReplyMarkup @{ inline_keyboard = @(,(Get-NewsLockReplyButtons -Request $script:NewsLockRequest)) } -Deferred:$FromWeb
    }
    if ($FromWeb) { return $true }
    $persistNote = if ($requestPersisted) { '' } else { "`n$(T news.requestNotSaved)" }
    $sentKey = if ($webOwner) { 'news.webRequestSent' } else { 'news.requestSent' }
    Send-TelegramMessage -ChatId $ChatId -Text (T $sentKey $(Get-UserDisplayName -UserId ([long]$draft.OwnerUserId)) $(Get-ArabicCountNoun -Count $minutes -One 'دقيقة' -Two 'دقيقتان' -Few 'دقائق' -Many 'دقيقة' -EnglishOne 'minute' -EnglishMany 'minutes') $persistNote) -ReplyMarkup (Get-NewsTickerManagementKeyboard -ChatId $ChatId -UserId $UserId)
    return $true
}

function Test-NewsLockRequestDraft {
    param($Request, $Draft)
    $requestId = [string](Get-JsonProp $Request 'Id')
    return [long](Get-JsonProp $Request 'OwnerUserId') -eq [long](Get-JsonProp $Draft 'OwnerUserId') -and
        [string](Get-JsonProp $Request 'DraftId') -ceq [string](Get-JsonProp $Draft 'Id') -and
        (-not $requestId -or [string](Get-JsonProp $Draft 'DeniedLockRequestId') -cne $requestId)
}

function Get-NewsLockReplyButtons {
    param($Request)
    $requestId = [string](Get-JsonProp $Request 'Id')
    @{ text = (T 'news.handLock'); callback_data = "news:lockgrant:$requestId" }
    @{ text = (T 'news.stillWorking'); callback_data = "news:lockdeny:$requestId" }
}

function Test-NewsLockReply {
    param([string]$Data, [long]$UserId)
    $reply = [regex]::Match($Data, '^news:lock(?:grant|deny):([a-f0-9]{32})$')
    $request = $script:NewsLockRequest
    $draft = Get-NewsTickerDraft -UserId $UserId
    return ($reply.Success -and $UserId -gt 0 -and $request -and $draft -and
        -not (Test-NewsTickerDraftOpen -Draft $draft) -and
        $reply.Groups[1].Value -ceq [string](Get-JsonProp $request 'Id') -and
        (Test-NewsLockRequestDraft -Request $request -Draft $draft))
}

function Test-NewsLockRequesterAuthorized {
    param($Request)
    $requester = [long]$Request.RequesterUserId
    $requesterChat = [long]$Request.RequesterChatId
    if ($requesterChat -le 0) { $requesterChat = $requester }
    return (Test-Authorized -ChatId $requesterChat -UserId $requester)
}

function Complete-NewsLockRelease {
    <# A web-only owner, a web request or a shared draft uses an in-place
       handover. Private Telegram-to-Telegram requests keep the receipt flow. #>
    param([switch]$Denied, [string]$Reason = 'auto')
    $request = $script:NewsLockRequest
    if (-not $request) { return $false }
    $draft = Get-NewsTickerDraft
    $preserveDraft = [bool](Get-JsonProp $request 'PreserveDraft')
    $requesterAuthorized = -not $Denied -and (Test-NewsLockRequesterAuthorized -Request $request)
    if ($preserveDraft -and $requesterAuthorized -and $draft -and (Test-NewsLockRequestDraft -Request $request -Draft $draft)) {
        $owner = [long]$request.OwnerUserId
        return (Open-NewsTickerDraftToAll -ChatId $owner -UserId $owner)
    }
    $script:NewsLockRequest = $null
    # Clearing the file is what stops a settled request coming back at the next
    # start and granting a lock somebody already handed over or refused.
    if (-not (Save-NewsLockRequest)) {
        if ($Denied) {
            if (-not $draft -or -not (Test-NewsLockRequestDraft -Request $request -Draft $draft)) { return $false }
            $candidate = Copy-NewsTickerDraft -Draft $draft
            $candidate['DeniedLockRequestId'] = [string](Get-JsonProp $request 'Id')
            if (-not (Save-NewsTickerDraft -Draft $candidate)) {
                # A failed write cannot turn the owner's answer into silence.
                $request['AutoGrantSuspended'] = $true
                $script:NewsLockRequest = $request
                Save-NewsLockRequest | Out-Null
                return $false
            }
            $script:NewsTickerDraft = $candidate
        }
        Write-BridgeLog 'Settled news lock request could not be cleared from disk; it may be restored on the next start.' 'ERROR'
    }

    if ($Denied) {
        Send-TelegramMessage -ChatId ([long]$request.RequesterChatId) -Text (T 'news.handoverRefused' $(Get-UserDisplayName -UserId ([long]$request.OwnerUserId)))
        Write-BridgeLog "News lock request from $($request.RequesterUserId) was denied by $($request.OwnerUserId)"
        return $false
    }

    if (-not $requesterAuthorized) { return $false }
    if ($draft -and (Test-WebOnlyUserId -UserId ([long](Get-JsonProp $draft 'OwnerUserId')))) { return $false }
    if ($draft -and -not (Test-NewsLockRequestDraft -Request $request -Draft $draft)) {
        # A fresh draft may belong to the same person who held the previous one.
        Write-BridgeLog "News lock request from $($request.RequesterUserId) lapsed: the requested draft was replaced or changed owners" 'WARN'
        Send-TelegramMessage -ChatId ([long]$request.RequesterChatId) -Text (T 'news.ownerChanged') `
            -ReplyMarkup (Get-NewsTickerManagementKeyboard -ChatId ([long]$request.RequesterChatId) -UserId ([long]$request.RequesterUserId))
        return $false
    }
    $items = @(if ($draft) { $draft.Items } else { @() })
    if ($draft -and [long]$request.OwnerChatId -gt 0 -and $items.Count -gt 0) {
        $position = 0
        $body = @($items | ForEach-Object { $position++; "$position. $_" }) -join "`n"
        Send-TelegramMessage -ChatId ([long]$request.OwnerChatId) -Text (T 'news.yourDraftText' $($items.Count) $body)
    }
    if ($draft) { Remove-NewsTickerDraft }

    # Hold the empty slot for the person the hand-over was decided in favour of.
    # Emptying it and asking them to press a button is a race everyone else can
    # win, and losing it silently undoes the whole negotiation.
    Set-NewsLockReservation -UserId ([long]$request.RequesterUserId) | Out-Null

    Write-BridgeLog "News lock handed to $($request.RequesterUserId) ($Reason)" 'WARN'
    Add-AuditEntry (T 'news.lockHandedAudit' $(Get-UserDisplayName -UserId ([long]$request.RequesterUserId)) $Reason)
    if ([long]$request.OwnerChatId -gt 0) {
        Send-TelegramMessage -ChatId ([long]$request.OwnerChatId) -Text (T 'news.lockHandedOver')
    }
    $hold = Get-SettingInt 'NewsLockGrantHoldSeconds' 0
    $holdNote = if ($hold -gt 0) { (T 'news.lockYoursFor' $(Get-ArabicCountNoun -Count $hold -One 'ثانية' -Two 'ثانيتان' -Few 'ثوانٍ' -Many 'ثانية' -EnglishOne 'second' -EnglishMany 'seconds')) } else { '' }
    Send-TelegramMessage -ChatId ([long]$request.RequesterChatId) -Text (T 'news.youMayEdit' $holdNote) `
        -ReplyMarkup (Get-NewsTickerManagementKeyboard -ChatId ([long]$request.RequesterChatId) -UserId ([long]$request.RequesterUserId))
    return $true
}

function Resolve-NewsLockRequestOnRelease {
    <#
        Settles a pending unlock request when the owner releases on their own.

        Whoever asked has been waiting on a window measured in minutes, and
        dropping the slot into a free-for-all would hand it to whoever
        happened to be looking at their screen - the same race
        Get-NewsLockReservation was written to end. So the request is closed in
        their favour and the slot is held for them exactly as a granted
        hand-over holds it.
    #>
    param($Draft, [Parameter(Mandatory)][string]$Text)
    $request = $script:NewsLockRequest
    if (-not $request -or -not (Test-NewsLockRequestDraft -Request $request -Draft $Draft)) { return 0 }
    $script:NewsLockRequest = $null
    if (-not (Save-NewsLockRequest)) {
        Write-BridgeLog 'Settled news lock request could not be cleared from disk; it may be restored on the next start.' 'ERROR'
    }
    if ((Get-JsonProp $request 'AutoGrantSuspended') -or -not (Test-NewsLockRequesterAuthorized -Request $request)) { return 0 }
    $requester = [long]$request.RequesterUserId
    Set-NewsLockReservation -UserId $requester | Out-Null
    $hold = Get-SettingInt 'NewsLockGrantHoldSeconds' 0
    $holdNote = if ($hold -gt 0) { (T 'news.lockYoursFor' $(Get-ArabicCountNoun -Count $hold -One 'ثانية' -Two 'ثانيتان' -Few 'ثوانٍ' -Many 'ثانية' -EnglishOne 'second' -EnglishMany 'seconds')) } else { '' }
    Write-BridgeLog "News lock request from $requester settled by the owner's own release"
    Add-AuditEntry (T 'news.unlockSettledAudit' $(Get-UserDisplayName -UserId $requester))
    if ([long]$request.RequesterChatId -gt 0) {
        Send-TelegramMessage -ChatId ([long]$request.RequesterChatId) -Text "$Text$holdNote" `
            -ReplyMarkup (Get-NewsTickerManagementKeyboard -ChatId ([long]$request.RequesterChatId) -UserId $requester)
    }
    return $requester
}

function Send-NewsDraftReceipt {
    <#
        Hands a draft's items back to a person as text before it goes.

        Every other way a draft ends already does this - the lock hand-over
        since 5.5, the idle expiry since 8.x - except the one an operator
        presses themselves. 🗑 إلغاء المسودة deleted the lot in silence, which
        made it the most dangerous button on the screen and the easiest to
        mis-tap.
    #>
    param([Parameter(Mandatory)][long]$ChatId, $Items, [string]$Header = (T 'news.draftTextBeforeDelete'))
    $list = @($Items)
    if ($ChatId -le 0 -or $list.Count -eq 0) { return $false }
    $numbered = @(for ($i = 0; $i -lt $list.Count; $i++) { "$($i + 1). $($list[$i])" })
    Send-TelegramPagedText -ChatId $ChatId -Text ("$Header`n" + ($numbered -join "`n"))
    return $true
}

function Open-NewsTickerDraftToAll {
    <#
        Hands the draft to whoever edits next, items and all.

        Complete-NewsLockRelease does the opposite - it mails the items back
        to their owner and deletes them - and deliberately so: handing
        somebody's unpublished work to the person who just pressured them for
        it would be worse than losing it. This is the other case entirely. The
        owner decided, and the list they built is the very thing the next
        editor needs, so the draft stays where it is and simply stops
        belonging to anyone.
    #>
    param([Parameter(Mandatory)][long]$ChatId, [Parameter(Mandatory)][long]$UserId, [switch]$Force)
    $draft = Get-NewsTickerDraft -UserId $UserId
    if ($Force -and (Test-Admin -ChatId $ChatId -UserId $UserId)) { $draft = Get-NewsTickerDraft }
    if (-not $draft) { return $false }
    $owner = [long](Get-JsonProp $draft 'OwnerUserId')
    $ownerChat = [long](Get-JsonProp $draft 'OwnerChatId')
    $ownedDraft = $draft
    $draft = Copy-NewsTickerDraft -Draft $draft
    $count = @($draft.Items).Count
    $draft['IsOpen'] = $true
    $draft['OwnerUserId'] = 0
    $draft['OwnerChatId'] = 0
    # Kept so the draft still has somebody to talk to. Nobody owns it, but the
    # expiry warning and the hand-back are addressed to a person, and without
    # this an unclaimed draft would die in silence with its items.
    $draft['HandedOverBy'] = $owner
    $draft['HandedOverChatId'] = $ownerChat
    $draft['HandedOverAt'] = (Get-Date).ToString('o')
    # A fresh idle window for whoever takes it: the expiry clock measures how
    # long a draft sat untouched, and the next editor has not had their turn.
    $draft['UpdatedAt'] = (Get-Date).ToString('o')
    # The window restarts, so the warning owes itself again to whoever holds it.
    Remove-JsonProp -Object $draft -Name 'WarnedAt'
    Clear-NewsTickerScheduleFields -Draft $draft
    Remove-JsonProp -Object $draft -Name 'WebShareId'
    Remove-JsonProp -Object $draft -Name 'WebRowKeys'
    $pendingRequest = $script:NewsLockRequest
    if ($pendingRequest -and -not (Get-JsonProp $pendingRequest 'AutoGrantSuspended') -and
        (Test-NewsLockRequestDraft -Request $pendingRequest -Draft $ownedDraft)) {
        $hold = Get-SettingInt 'NewsLockGrantHoldSeconds' 0
        if ($hold -gt 0 -and (Test-NewsLockRequesterAuthorized -Request $pendingRequest)) {
            $draft['ReservedForUserId'] = [long]$pendingRequest.RequesterUserId
            $draft['ReservedUntil'] = [datetimeoffset]::Now.AddSeconds($hold).ToString('o')
        }
    }
    if (-not (Save-NewsTickerDraft -Draft $draft)) { return $false }
    $script:NewsTickerDraft = $draft
    Write-BridgeLog "User $UserId opened the news draft ($count item(s)) to everyone"
    Add-AuditEntry (T 'news.draftOpenedAudit' $(Format-UserAuditActor -UserId $UserId) $(Get-ArabicCountNoun -Count $count -One 'خبر' -Two 'خبران' -Few 'أخبار' -Many 'خبرًا' -EnglishOne 'headline' -EnglishMany 'headlines'))
    Resolve-NewsLockRequestOnRelease -Draft $ownedDraft `
        -Text (T 'news.draftOpened' $(Get-UserDisplayName -UserId $owner)) | Out-Null
    return $true
}

function Update-NewsLockRequest {
    <# Grants a pending request once its window has passed. Silence is the
       grant condition: an operator who has gone home cannot answer, and the
       ticker cannot wait for them. #>
    $request = $script:NewsLockRequest
    if (-not $request -or (Get-JsonProp $request 'AutoGrantSuspended')) { return }
    $minutes = [math]::Max(1, (Get-SettingInt 'NewsLockRequestMinutes' 1))
    if (((Get-Date) - [datetime]$request.RequestedAt).TotalMinutes -lt $minutes) { return }
    Complete-NewsLockRelease -Reason 'no reply within the window' | Out-Null
}

function Get-NewsSheetConfirmPrompt {
    <# One prompt carrying every fact that matters, rather than a generic
       "are you sure" followed by a second warning about the draft owner. Both
       pulls overwrite something, and since the pull is open to operators a
       stray tap must not be enough to rewrite the ticker. #>
    param([ValidateSet('air', 'draft')][string]$Target = 'air')
    $lines = [System.Collections.Generic.List[string]]::new()
    if ($Target -eq 'air') {
        $lines.Add((T 'news.confirmSheetPublish'))
        $snapshot = Get-NewsTickerConfiguredSnapshot
        if ($snapshot.Success) { $lines.Add((T 'news.willReplace' $(@($snapshot.Items).Count))) }
    }
    else {
        $lines.Add((T 'news.confirmSheetDraft'))
        $lines.Add((T 'news.nothingUntilPublish'))
    }
    $draft = Get-NewsTickerDraft
    if (Test-NewsTickerDraftOpen -Draft $draft) { $lines.Add((T 'news.openDraftWillBeReplaced' $(@($draft.Items).Count))) }
    elseif ($draft) { $lines.Add((T 'news.draftHeldWillBeReplaced' $(Get-UserDisplayName -UserId ([long]$draft.OwnerUserId)))) }
    return ($lines -join "`n")
}

function Get-NewsSheetConfirmKeyboard {
    param([ValidateSet('air', 'draft')][string]$Target = 'air')
    $go = if ($Target -eq 'air') { @{text=(T 'news.yesPublish');callback_data='news:sheetconfirm';style='danger'} }
    else { @{text=(T 'news.yesLoadDraft');callback_data='news:sheetdraftconfirm';style='success'} }
    return @{inline_keyboard=@(,@($go, @{text=(T 'common.cancel');callback_data='news:refresh'}))}
}

function Get-NewsSheetPullLockDenial {
    <# A sheet pull is an edit to the ticker, so it belongs inside the lock
       like every other edit.

       Both pulls rewrite what the newsroom sees: one goes straight to air, the
       other replaces the draft. Neither used to need the lock when no draft
       existed, so any operator with pull access could rewrite the ticker while
       the person who had just published was still looking at it, and the
       buttons sat on the screen inviting exactly that. Holding the lock first
       makes the single-writer rule the whole news screen is built on true of
       the sheet path as well.

       Returns the reason to refuse, or an empty string when the pull is
       allowed - the same shape Get-CallbackRefusal already speaks. #>
    param([long]$ChatId = 0, [long]$UserId = 0)
    if ($UserId -eq 0) { $UserId = $ChatId }
    $draft = Get-NewsTickerDraft
    if (-not $draft) {
        return (T 'news.sheetNeedsLock')
    }
    if (Test-NewsTickerDraftOpen -Draft $draft) {
        return (T 'news.draftUnowned')
    }
    if ([long]$draft.OwnerUserId -ne $UserId) {
        return (T 'news.pullNeedsLock' $(Get-UserDisplayName -UserId ([long]$draft.OwnerUserId)))
    }
    return ''
}

function Test-NewsSheetPullAccess {
    <# Who may pull the sheet. Open to every authorised operator by default:
       the content is whatever the newsroom sheet already says, so a pull
       publishes editorial copy rather than anything the presser typed. Set
       AllowOperatorsSheetPull to false to put it back behind the administrator
       bar, the same way the other AllowOperators* news switches work. #>
    param([long]$ChatId = 0, [long]$UserId = 0)
    if ($UserId -eq 0) { $UserId = $ChatId }
    if (Test-Admin -ChatId $ChatId -UserId $UserId) { return $true }
    return [bool](Get-Setting 'AllowOperatorsSheetPull')
}

function Start-NewsSheetCsvDownload {
    <# Downloads the sheet's CSV export. The content ends up on air, so this is
       a trust boundary: https only, a byte cap so a runaway document cannot
       exhaust memory, and a bounded timeout so a hung request cannot stall
       the tick. #>
    param(
        [AllowEmptyString()][string]$Url = '',
        [int]$TimeoutSeconds = 30,
        [int]$MaxBytes = 1048576
    )
    if ([string]::IsNullOrWhiteSpace($Url)) {
        return @{ Error = (T 'news.sheetUrlUnset') }
    }
    if ($Url -notmatch '^https://') {
        return @{ Error = (T 'news.sheetUrlHttps') }
    }
    $client = $null
    try {
        $handler = [System.Net.Http.HttpClientHandler]::new()
        $handler.MaxAutomaticRedirections = 5
        $handler.AutomaticDecompression = [System.Net.DecompressionMethods]::All
        $client = [System.Net.Http.HttpClient]::new($handler)
        $client.Timeout = [TimeSpan]::FromSeconds([math]::Max(1, $TimeoutSeconds))
        $client.MaxResponseContentBufferSize = $MaxBytes
        $download = $client.GetAsync($Url, [System.Net.Http.HttpCompletionOption]::ResponseContentRead)
        return @{ Client = $client; Task = $download; Error = '' }
    }
    catch {
        if ($client) { $client.Dispose() }
        return @{ Error = $_.Exception.GetBaseException().GetType().Name }
    }
}

function Receive-NewsSheetCsvDownload {
    param([Parameter(Mandatory)][hashtable]$Transfer)
    $response = $null
    try {
        $response = $Transfer.Task.GetAwaiter().GetResult()
        if (-not $response.IsSuccessStatusCode) { return @{ Success = $false; Csv = ''; Error = "HTTP $([int]$response.StatusCode)" } }
        $contentType = $response.Content.Headers.ContentType
        if ($contentType -and $contentType.MediaType -notin 'text/csv', 'text/plain', 'application/csv', 'application/octet-stream', 'application/vnd.ms-excel') {
            return @{ Success = $false; Csv = ''; Error = 'Unexpected CSV response type.' }
        }
        $bytes = $response.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()
        $utf8 = [Text.UTF8Encoding]::new($false, $true)
        return @{ Success = $true; Csv = $utf8.GetString($bytes).TrimStart([char]0xFEFF); Error = '' }
    }
    catch { return @{ Success = $false; Csv = ''; Error = $_.Exception.GetBaseException().GetType().Name } }
    finally {
        if ($response) { $response.Dispose() }
        $Transfer.Client.Dispose()
    }
}

function Get-NewsSheetCsvText {
    param([AllowEmptyString()][string]$Url = '', [int]$TimeoutSeconds = 30, [int]$MaxBytes = 1048576)
    $transfer = Start-NewsSheetCsvDownload -Url $Url -TimeoutSeconds $TimeoutSeconds -MaxBytes $MaxBytes
    if ($transfer.Error) { return @{ Success = $false; Csv = ''; Error = $transfer.Error } }
    return Receive-NewsSheetCsvDownload -Transfer $transfer
}

function Get-NewsSheetChangeSummary {
    <# Order counts: the ticker reads in sequence, so moving the lead story is
       a real change even when the set of headlines is identical. #>
    param([AllowNull()][string[]]$Before = @(), [AllowNull()][string[]]$After = @())
    $previous = @($Before)
    $current = @($After)
    $previousSet = [Collections.Generic.HashSet[string]]::new([string[]]$previous, [StringComparer]::Ordinal)
    $currentSet = [Collections.Generic.HashSet[string]]::new([string[]]$current, [StringComparer]::Ordinal)
    $added = @($current | Where-Object { -not $previousSet.Contains($_) }).Count
    $removed = @($previous | Where-Object { -not $currentSet.Contains($_) }).Count
    $changed = -not [string]::Equals(($previous -join [char]0x001F), ($current -join [char]0x001F), [StringComparison]::Ordinal)
    return [pscustomobject]@{ Added = $added; Removed = $removed; Changed = $changed; Total = $current.Count }
}

function Get-NewsSheetNoticeText {
    param($Summary, [string]$Trigger = 'auto', [long]$UserId = 0, [string]$SheetOperatorName = '')
    $source = if ($Trigger -eq 'manual' -and $UserId) {
        $actor = if ($SheetOperatorName) { $SheetOperatorName } else { Get-UserDisplayName -UserId $UserId }
        T 'news.byHandBy' $actor
    } else { T 'news.automatically' }
    $lines = @(
        (T 'news.updatedFromSheetAudit' $source)
        (T 'news.nowOnAir' $($Summary.Total))
    )
    if ($Summary.Added -gt 0) { $lines += (T 'news.new' $($Summary.Added)) }
    if ($Summary.Removed -gt 0) { $lines += (T 'news.removed' $($Summary.Removed)) }
    if ($Summary.Added -eq 0 -and $Summary.Removed -eq 0) { $lines += (T 'news.orderOnly') }
    return ($lines -join "`n")
}

function Get-NewsPublishOutcomeText {
    <#
        What the publish did, in both places it lands.

        A publish from Telegram writes the ticker AND mirrors it back to the
        sheet, and the message said only that the ticker was written. So the
        one failure that matters here - the air is right and the sheet is now
        behind - reached the operator as a success, and the sheet stayed wrong
        until somebody happened to read bridge.log.

        Silent about the sheet only when there is no write-back configured:
        a station that never set one should not read a line about it on every
        publish.
    #>
    param([Parameter(Mandatory)]$Result, [Parameter(Mandatory)][string]$Lead)
    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add($Lead)
    if ([bool](Get-JsonProp $Result 'SheetSaved')) {
        $lines.Add((T 'news.sheetUpdatedToo'))
    }
    else {
        $reason = [string](Get-JsonProp $Result 'SheetError')
        if ($reason) {
            # Trimmed: this can carry a whole HTTP body from the Apps Script.
            if ($reason.Length -gt 140) { $reason = $reason.Substring(0, 139) + '…' }
            $lines.Add((T 'news.sheetNotUpdated' $reason))
            $lines.Add((T 'news.airAlreadyPublished'))
        }
    }
    return ($lines -join "`n")
}

function Get-NewsSheetNoticeAudience {
    <# Who hears that the ticker changed. Administrators by default: they own
       the sheet and are the ones who would have to undo a bad publish. "all"
       adds every authorised chat, for a newsroom that wants the whole desk to
       see what went out. #>
    param([string]$Scope = '')
    if ([string]::IsNullOrWhiteSpace($Scope)) { $Scope = [string](Get-Setting 'NewsSheetNotifyScope') }
    if ($Scope -eq 'none') { return @() }
    $admins = @(Get-AdminNotifyIds)
    if ($Scope -ne 'all') { return @($admins) }
    $everyone = @(@(Get-JsonProp $config 'AllowedChatIds') | ForEach-Object { [long]$_ })
    return @(@($admins + $everyone) | Sort-Object -Unique)
}

function Send-NewsSheetNotice {
    param([Parameter(Mandatory)][string]$Text, [AllowEmptyString()][string]$Cause = '', [switch]$Deferred)
    foreach ($chat in @(Get-NewsSheetNoticeAudience)) {
        Send-TelegramMessage -ChatId ([long]$chat) -Text $Text -Cause $Cause -Deferred:$Deferred
    }
}

function Invoke-NewsSheetSync {
    <# Pulls the sheet and publishes it through the same validated, atomic
       writer the Telegram screens use, so the sheet cannot race a person:
       one publisher, one backup trail, one hash check.

       An automatic run yields to anyone holding the draft. Overwriting a
       half-typed draft destroys work the operator cannot get back and gives
       them no clue why. A manual run is a deliberate act, so it proceeds -
       but it still names the current owner and asks first. #>
    param(
        [ValidateSet('auto', 'manual')][string]$Trigger = 'manual',
        [ValidateSet('air', 'draft')][string]$Target = 'air',
        [long]$UserId = 0,
        [long]$ChatId = 0,
        [switch]$Confirmed
    )
    $stop = { param([string]$Message, [bool]$Skip = $false, [bool]$Ask = $false)
        [pscustomobject]@{ Success = $false; Skipped = $Skip; Unchanged = $false; Drafted = $false
            NeedsConfirmation = $Ask; Items = @(); Summary = $null; Error = $Message } }
    # A draft belongs to somebody. An unattended run has no owner to give it
    # to, so the review target is a deliberate act by a named person.
    if ($Target -eq 'draft' -and $UserId -le 0) { return (& $stop (T 'news.draftNeedsUser')) }

    $url = [string](Get-Setting 'NewsSheetCsvUrl')
    if ([string]::IsNullOrWhiteSpace($url)) { return (& $stop (T 'news.sheetNotConfigured')) }

    $draft = Get-NewsTickerDraft
    if ($draft) {
        $owner = [long]$draft.OwnerUserId
        if ($Trigger -eq 'auto') {
            $held = if ($owner -gt 0) { "held by user $owner" } else { 'open to everyone' }
            Write-BridgeLog "News sheet sync skipped: draft $held" 'WARN'
            return (& $stop (T 'news.syncSkipped') $true $false)
        }
        if (Test-NewsTickerDraftOpen -Draft $draft) {
            # Nobody's lock is being broken - but somebody's unpublished work
            # still is, so the confirmation stands for everyone.
            if (-not $Confirmed) {
                return (& $stop (T 'news.openDraftWarning') $false $true)
            }
        }
        elseif ($owner -ne $UserId) {
            # Breaking somebody else's lock is an administrator action
            # everywhere else in the news screens, and a sheet pull destroys
            # that draft just as surely as 🔓 إلغاء القفل does. An operator is
            # pointed at the request instead, which the owner answers.
            if (-not (Test-Admin -ChatId $ChatId -UserId $UserId)) {
                return (& $stop (T 'news.draftHeldUseUnlock' $(Get-UserDisplayName -UserId $owner)))
            }
            if (-not $Confirmed) {
                return (& $stop (T 'news.draftHeldConfirmReplaces' $(Get-UserDisplayName -UserId $owner)) $false $true)
            }
        }
    }

    $download = Get-NewsSheetCsvText -Url $url `
        -TimeoutSeconds (Get-SettingInt 'NewsSheetTimeoutSeconds' 1) `
        -MaxBytes (Get-SettingInt 'NewsImportMaxBytes' 1)
    if (-not $download.Success) {
        Write-BridgeLog "News sheet download failed: $($download.Error)" 'ERROR'
        return (& $stop (T 'news.sheetDownloadFailed' $($download.Error)))
    }

    $items = @(ConvertFrom-NewsSheetCsv -Csv $download.Csv)
    if ($items.Count -eq 0) {
        # A sheet that failed to render, or one somebody cleared by accident,
        # must not take the ticker off air with it. Clearing stays a manual,
        # confirmed action on the news screen.
        return (& $stop (T 'news.sheetEmpty'))
    }

    $snapshot = Get-NewsTickerConfiguredSnapshot
    $current = if ($snapshot.Success) { @($snapshot.Items) } else { @() }
    $summary = Get-NewsSheetChangeSummary -Before $current -After $items

    if ($Target -eq 'draft') {
        # Straight into the draft so the sheet can be read, reordered, or
        # corrected before any of it reaches air. Routed through the ordinary
        # draft import so the same length, count, and duplicate rules apply.
        $text = ConvertTo-NewsTickerText -Items $items -Separator ([string](Get-Setting 'NewsItemSeparator'))
        $validated = ConvertFrom-NewsTickerText -Text $text -Separator ([string](Get-Setting 'NewsItemSeparator')) `
            -MaxItemLength (Get-SettingInt 'NewsMaxItemLength' 1) -MaxItems (Get-SettingInt 'NewsMaxItems' 1)
        if (-not $validated.Success) { return (& $stop (T 'news.sheetLoadFailed' $($validated.Error))) }
        # An open draft is adopted by Start-NewsTickerDraft below rather than
        # thrown away: its items are about to be replaced by the sheet either
        # way, but the draft itself is the thing somebody handed over.
        if ($draft -and -not (Test-NewsTickerDraftOpen -Draft $draft) -and [long]$draft.OwnerUserId -ne $UserId) { Remove-NewsTickerDraft }
        if (-not (Get-NewsTickerDraft -UserId $UserId)) {
            $started = Start-NewsTickerDraft -ChatId $ChatId -UserId $UserId
            if (-not $started.Success) { return (& $stop $started.Error) }
        }
        $import = Import-NewsTickerTextToDraft -UserId $UserId -Text $text -Mode replace
        if (-not $import.Success) { return (& $stop (T 'news.sheetLoadFailed' $($import.Error))) }
        return [pscustomobject]@{ Success = $true; Skipped = $false; Unchanged = $false; Drafted = $true
            NeedsConfirmation = $false; Items = $items; Summary = $summary; Error = '' }
    }

    if (-not $summary.Changed) {
        return [pscustomobject]@{ Success = $false; Skipped = $false; Unchanged = $true; Drafted = $false
            NeedsConfirmation = $false; Items = $items; Summary = $summary; Error = '' }
    }

    $result = Publish-NewsTickerFile -Path ([string](Get-Setting 'NewsFilePath')) -Items $items `
        -ExpectedHash ([string]$snapshot.Hash) -Separator ([string](Get-Setting 'NewsItemSeparator')) `
        -BackupDirectory $script:newsBackupDirectory -BackupKeepFiles (Get-SettingInt 'NewsBackupKeepFiles' 1) `
        -MaxItemLength (Get-SettingInt 'NewsMaxItemLength' 1) -MaxItems (Get-SettingInt 'NewsMaxItems' 1)
    if (-not $result.Success) {
        Write-BridgeLog "News sheet publish failed: $($result.Error)" 'ERROR'
        return (& $stop (T 'news.sheetPublishFailed' $($result.Error)))
    }

    if ($draft) { Remove-NewsTickerDraft }
    $who = if ($Trigger -eq 'manual' -and $UserId) { Get-UserDisplayName -UserId $UserId } else { (T 'news.autoSync') }
    Add-AuditEntry (T 'news.publishedFromSheetAudit' $who $($items.Count))
    Write-NewsPublishRecord -UserId $UserId -ItemCount $items.Count -Source $(if ($Trigger -eq 'auto') { 'auto' } else { 'sheet' })
    Send-NewsSheetNotice -Text (Get-NewsSheetNoticeText -Summary $summary -Trigger $Trigger -UserId $UserId)

    return [pscustomobject]@{ Success = $true; Skipped = $false; Unchanged = $false; Drafted = $false
        NeedsConfirmation = $false; Items = $items; Summary = $summary; Error = '' }
}

function Get-NewsTickerManagementKeyboard { param([long]$ChatId,[long]$UserId)
    $rows = @()
    $draft = Get-NewsTickerDraft
    $reservation = Get-NewsLockReservation
    $isOpen = Test-NewsTickerDraftOpen -Draft $draft
    if ((-not $draft -or $isOpen) -and $reservation -and [long]$reservation.UserId -ne $UserId) {
        # Showing the start button here would be a lie: the reservation refuses
        # it for as long as it lasts. It covers an open draft too - the whole
        # point of reserving is that the person who asked gets first refusal.
        $rows += , @(@{text=(T 'news.heldFor' $(Get-UserDisplayName -UserId ([long]$reservation.UserId)));callback_data='news:refresh'})
    }
    elseif ($isOpen) {
        # Left open on purpose, with its items. Continuing it is the offer,
        # so the button says so rather than saying 'start'.
        $rows += , @(@{text=(T 'news.carryOnDraft' $(@($draft.Items).Count));callback_data='news:start'}, @{text=(T 'news.importTxt');callback_data='news:import'})
    }
    elseif (-not $draft) {
        $rows += , @(@{text=(T 'news.startEditing');callback_data='news:start'}, @{text=(T 'news.importTxt');callback_data='news:import'})
    }
    elseif ([long]$draft.OwnerUserId -eq $UserId) {
        $pending = $script:NewsLockRequest
        if ($pending -and (Test-NewsLockRequestDraft -Request $pending -Draft $draft)) {
            $rows += , @(Get-NewsLockReplyButtons -Request $pending)
        }
        # First, as the bulletin's play is first: it is what the draft is for,
        # and it sat under five other rows. Colour still marks the one place a
        # mis-tap costs work.
        $rows += , @((New-BridgeButton -Text (T 'news.reviewPublish') -CallbackData 'news:publish' -Style 'success'),
            (New-BridgeButton -Text (T 'news.discardDraft') -CallbackData 'news:cancel' -Style 'danger'))
        $publishAt = Get-NewsPublishAt -Draft $draft
        if ($null -ne $publishAt) { $rows += , @(@{text=(T 'news.later.cancel' $($publishAt.ToLocalTime().ToString('HH:mm')));callback_data='news:latercancel'}) }
        else { $rows += , @(@{text=(T 'news.later.button');callback_data='news:later'}) }
        $rows += , @(@{text=(T 'news.addItem');callback_data='news:add'}, @{text=(T 'news.editOrder');callback_data='news:list'})
        $rows += , @(@{text=(T 'news.importTxt');callback_data='news:import'}, @{text=(T 'news.preview');callback_data='news:preview'})
        if ((Test-Admin -ChatId $ChatId -UserId $UserId) -or (Get-Setting 'AllowOperatorsClearAllNews')) {
            $rows += , @((New-BridgeButton -Text (T 'news.clearAll') -CallbackData 'news:clear' -Style 'danger'))
        }
        # Leaving without publishing, which until now meant destroying the
        # draft or waiting for somebody to ask for it.
        $rows += , @(@{text=(T 'news.handOverDraft');callback_data='news:handover'})
        if ($script:NewsPaused.Count -gt 0) { $rows += , @(@{text=(T 'news.paused.open' $script:NewsPaused.Count);callback_data='news:paused'}) }
    }
    else {
        $rows += , @(@{text=(T 'news.with' $(Get-UserDisplayName -UserId ([long]$draft.OwnerUserId)));callback_data='news:refresh'})
        if ((Get-JsonProp $draft 'Id') -or -not (Test-WebOnlyUserId -UserId ([long](Get-JsonProp $draft 'OwnerUserId')))) {
            $rows += , @(@{text=(T 'news.requestUnlock');callback_data='news:lockrequest'})
        }
        if (Test-Admin -ChatId $ChatId -UserId $UserId) {
            $rows += , @(@{text=(T 'news.forceUnlock');callback_data='news:unlock'})
        }
    }
    if ((Test-Admin -ChatId $ChatId -UserId $UserId) -or (Get-Setting 'AllowOperatorsRestoreNews')) {
        $rows += , @(@{text=(T 'news.backups');callback_data='news:backups'})
    }
    # Drawn only for whoever holds the lock, and refused for anyone else by
    # Get-CallbackRefusal - a button already delivered to a screen can still be
    # pressed after the lock moves, so hiding it is not on its own a rule.
    if ([string]::IsNullOrWhiteSpace((Get-NewsSheetPullLockDenial -ChatId $ChatId -UserId $UserId)) -and
        (Test-NewsSheetPullAccess -ChatId $ChatId -UserId $UserId) -and
        -not [string]::IsNullOrWhiteSpace([string](Get-Setting 'NewsSheetCsvUrl'))) {
        $rows += , @(@{text=(T 'news.pullPublish');callback_data='news:sheet'}, @{text=(T 'news.pullDraft');callback_data='news:sheetdraft'})
    }
    # The automatic sheet sync publishes to air on its own clock and used to
    # report only to bridge.log; this is where whoever owns the ticker asks
    # whether it ran and what it pushed.
    $rows += , @(@{text=(T 'news.sets.open' $script:NewsSets.Count);callback_data='news:sets'})
    $rows += , @(@{text=(T 'news.executionLog');callback_data='schedule:execlog:news'}, @{text=(T 'news.refresh');callback_data='news:refresh'})
    $rows += , @(@{text=(T 'common.home');callback_data='menu:main'})
    return @{inline_keyboard=$rows}
}

function Edit-TelegramMessageText {
    <# Edits an existing message in place so interactive screens (e.g. the
       news reorder list) never pile up duplicate messages with stale
       buttons. Falls back to returning $false so callers can resend. #>
    param([Parameter(Mandatory)][long]$ChatId,[Parameter(Mandatory)][int]$MessageId,
        [Parameter(Mandatory)][string]$Text,[hashtable]$ReplyMarkup,
        [ValidateSet('', 'HTML')][string]$ParseMode = '')
    $body = @{ chat_id = $ChatId; message_id = $MessageId; text = $Text }
    if ($ParseMode) { $body.parse_mode = $ParseMode }
    if ($ReplyMarkup) { $body.reply_markup = (ConvertTo-TelegramReplyMarkupJson -ReplyMarkup $ReplyMarkup) }
    $request = Invoke-BridgeTelegramRequest -Uri "$apiBase/editMessageText" -Method Post -Body $body `
        -TimeoutSec (Get-SettingInt 'TelegramRequestTimeoutSeconds' 1) -MaxAttempts 3
    # Unchanged is redrawn: refreshing a screen nothing has changed on is the
    # common case, and treating Telegram's refusal as failure made the caller
    # send a duplicate copy instead.
    if (-not $request.Success -and [string]$request.Error -like '*message is not modified*') { return $true }
    if (-not $request.Success) { Write-BridgeLog "Failed to edit Telegram message ${MessageId}: $($request.Error)" "WARN"; return $false }
    return $true
}

function Show-NewsTickerDeleteConfirm {
    <# Deleting used to happen on the first tap. A news item is text somebody
       typed, and the list is scrolled with a thumb, so a mis-tap silently
       lost work. The confirmation shows the item being removed - the number
       alone is not enough to recognise it. #>
    param([long]$ChatId, [long]$UserId, [int]$Index, [int]$MessageId = 0)
    $draft = Get-NewsTickerDraft -UserId $UserId
    if (-not $draft -or $Index -lt 0 -or $Index -ge @($draft.Items).Count) { return $false }
    $item = [string]$draft.Items[$Index]
    $preview = if ($item.Length -gt 200) { $item.Substring(0, 200) + '…' } else { $item }
    $text = (T 'news.confirmDelete' $($Index + 1) $(@($draft.Items).Count) $preview)
    $revision = (Get-NewsTickerDraftRevision -Draft $draft).Substring(0, 20)
    $markup = @{inline_keyboard=@(
            , @((New-BridgeButton -Text (T 'news.yesDelete') -CallbackData "news:delete:${Index}:$revision" -Style 'danger'),
                (New-BridgeButton -Text (T 'common.cancel') -CallbackData "news:item:$Index")))}
    if ($MessageId -gt 0 -and (Edit-TelegramMessageText -ChatId $ChatId -MessageId $MessageId -Text $text -ReplyMarkup $markup)) { return $true }
    Send-TelegramMessage -ChatId $ChatId -Text $text -ReplyMarkup $markup
    return $true
}

function Import-NewsPaused {
    <# The shelf of paused headlines, read at start. An unreadable file is
       an empty shelf and a log line, never a bridge that will not start. #>
    $script:NewsPaused = [System.Collections.Generic.List[string]]::new()
    if (-not (Test-Path -LiteralPath $script:newsPausedFile) -and -not (Test-Path -LiteralPath "$script:newsPausedFile.bak")) { return }
    try {
        $storedShelf = Read-ValidatedJsonState -Path $script:newsPausedFile
        foreach ($item in @(Get-JsonProp (Get-JsonProp $storedShelf 'Data') 'Items')) {
            $text = [string]$item
            if (-not [string]::IsNullOrWhiteSpace($text) -and -not $script:NewsPaused.Contains($text)) { $script:NewsPaused.Add($text) }
        }
    }
    catch { Write-BridgeLog "Could not read news-paused.json: $(Protect-SensitiveText -Text $_.Exception.Message)" 'WARN' }
}

function Save-NewsPaused {
    param([System.Collections.Generic.List[string]]$Items = $script:NewsPaused)
    $payload = [pscustomobject]@{ SchemaVersion = 1; Items = @($Items) }
    # The writer never throws - it returns false - so the catch this once
    # had could not fire, and a full disk lost the shelf without a line.
    if (Write-BridgeValidatedJson -Path $script:newsPausedFile -Json ($payload | ConvertTo-Json -Depth 3)) { return $true }
    Write-BridgeLog "Could not write news-paused.json; the previous shelf is still saved" 'WARN'
    return $false
}

function Suspend-NewsTickerDraftItem {
    <#
        Takes a headline off the ticker without deleting it: out of the draft,
        onto the shelf. Borrowed from the programme boards' on/off row - a
        headline pulled for an hour used to be deleted and typed again.

        Pausing is not deleting, so it is the draft owner's to do whatever
        AllowOperatorsDeleteNews says; the text is kept, not lost.
    #>
    param([long]$UserId, [int]$Index)
    $draft = Get-NewsTickerDraft -UserId $UserId
    if (-not $draft -or $Index -lt 0 -or $Index -ge @($draft.Items).Count) { return $false }
    $items = [System.Collections.Generic.List[string]]::new([string[]]$draft.Items)
    $text = $items[$Index]
    $items.RemoveAt($Index)
    if ($script:NewsPaused.Contains($text)) { return (Set-NewsTickerDraftItems -Draft $draft -Items @($items)) }
    # Save the destination first. A failed second write can leave a duplicate,
    # but can never remove the only saved copy of the headline.
    $shelf = [System.Collections.Generic.List[string]]::new($script:NewsPaused)
    $shelf.Add($text)
    if (-not (Save-NewsPaused -Items $shelf)) { return $false }
    $saved = Set-NewsTickerDraftItems -Draft $draft -Items @($items)
    if ($saved -or -not (Save-NewsPaused -Items $script:NewsPaused)) { $script:NewsPaused = $shelf }
    return $saved
}

function Get-NewsPausedEntryToken {
    param([int]$Index)
    if ($Index -lt 0 -or $Index -ge $script:NewsPaused.Count) { return '' }
    $bytes = [Text.Encoding]::UTF8.GetBytes($script:NewsPaused[$Index])
    return [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).Substring(0, 20)
}

function Resume-NewsPausedItem {
    <# Back from the shelf into the draft, where new headlines go, through
       the same block insert a paste uses - so the limit and the duplicate
       rule are the draft's own. #>
    param([long]$UserId, [int]$Index)
    if (-not (Get-NewsTickerDraft -UserId $UserId) -or $Index -lt 0 -or $Index -ge $script:NewsPaused.Count) { return $false }
    $text = $script:NewsPaused[$Index]
    $inDraft = [Array]::IndexOf([string[]]@((Get-NewsTickerDraft -UserId $UserId).Items), $text) -ge 0
    $added = Add-NewsTickerDraftItems -UserId $UserId -Items @($text)
    if ($added -le 0 -and -not $inDraft) { return $false }
    $shelf = [System.Collections.Generic.List[string]]::new($script:NewsPaused)
    $shelf.RemoveAt($Index)
    if (-not (Save-NewsPaused -Items $shelf)) { return $false }
    $script:NewsPaused = $shelf
    return $true
}

function Clear-NewsTickerScheduleFields {
    param([Parameter(Mandatory)]$Draft)
    foreach ($key in 'PublishAt','PublishOperatorId','PublishOperatorName') { Remove-JsonProp $Draft $key }
}

function Set-NewsPublishAt {
    <#
        Asks the draft to publish itself at a time. Borrowed from the
        bulletin's "run later". The time rides the draft - saved with it,
        surviving a restart - and the draft stays editable until then: the
        tick publishes whatever the draft holds when the time comes.
    #>
    param([long]$UserId, [datetimeoffset]$At)
    $draft = Get-NewsTickerDraft -UserId $UserId
    if (-not $draft -or (Test-NewsTickerDraftOpen -Draft $draft) -or $At -le [datetimeoffset]::Now) { return $false }
    $candidate = Copy-NewsTickerDraft -Draft $draft
    Clear-NewsTickerScheduleFields -Draft $candidate
    $candidate.PublishAt = $At.ToString('o')
    $operatorName = Get-WebIntegrationOperatorName -Actor $UserId
    if ($operatorName) {
        $candidate.PublishOperatorId = $UserId
        $candidate.PublishOperatorName = $operatorName
    }
    if (-not (Save-NewsTickerDraft -Draft $candidate)) { return $false }
    $script:NewsTickerDraft = $candidate
    Add-AuditEntry (T 'news.later.audit' $($At.ToLocalTime().ToString('HH:mm')) $(Format-UserAuditActor -UserId $UserId))
    return $true
}

function Clear-NewsPublishAt {
    param([long]$UserId)
    $draft = Get-NewsTickerDraft -UserId $UserId
    if (-not $draft -or $null -eq (Get-NewsPublishAt -Draft $draft)) { return $false }
    $candidate = Copy-NewsTickerDraft -Draft $draft
    Clear-NewsTickerScheduleFields -Draft $candidate
    if (-not (Save-NewsTickerDraft -Draft $candidate)) { return $false }
    $script:NewsTickerDraft = $candidate
    return $true
}

function Get-NewsPublishAt {
    <# The draft's publish time, or $null. #>
    param($Draft)
    $stored = Get-JsonProp $Draft 'PublishAt'
    if ($stored -is [datetime] -or $stored -is [datetimeoffset]) { return [datetimeoffset]$stored }
    $moment = [datetimeoffset]::MinValue
    if ([datetimeoffset]::TryParse([string]$stored, [ref]$moment)) { return $moment }
    return $null
}

function Update-NewsScheduledPublish {
    <#
        Publishes a draft whose time has come, through Publish-NewsTickerDraft
        - the one publish path, with its conflict check, audit, sheet mirror
        and notice. A failure clears the time and tells the owner, rather than
        retrying on every tick; the draft is kept to fix and publish.

        A draft handed over to everyone has no owner to publish as, so its
        time is dropped and whoever set it is told.

        Minute-grained: the tick runs between long polls, so a publish lands
        within a poll of its minute - good enough for a ticker, and the poll
        timeout is not shortened for it.
    #>
    $draft = $script:NewsTickerDraft
    $at = Get-NewsPublishAt -Draft $draft
    if ($null -eq $at -or $at -gt [datetimeoffset]::Now) { return }
    $owner = [long](Get-JsonProp $draft 'OwnerUserId')
    $chat = [long](Get-JsonProp $draft 'OwnerChatId')
    if ((Test-NewsTickerDraftOpen -Draft $draft) -or $owner -le 0) {
        Clear-NewsTickerScheduleFields -Draft $draft
        Save-NewsTickerDraft | Out-Null
        $notify = if ($chat -gt 0) { $chat } else { [long](Get-JsonProp $draft 'HandedOverChatId') }
        if ($notify -gt 0) { Send-TelegramMessage -ChatId $notify -Text (T 'news.later.openDraft') }
        Write-BridgeExecutionRecord -Kind 'news' -Result 'failed' -Label (T 'news.later.label') -ErrorText 'draft handed over' | Out-Null
        return
    }
    $skipReason = if (-not (Get-Setting 'EnableNewsTickerManagement')) { 'ticker management disabled' }
        elseif (-not (Test-Authorized -ChatId $chat -UserId $owner)) { 'draft owner no longer authorized' }
        else { '' }
    if ($skipReason) {
        Clear-NewsTickerScheduleFields -Draft $draft
        Save-NewsTickerDraft | Out-Null
        Write-BridgeExecutionRecord -Kind 'news' -Result 'failed' -Label (T 'news.later.label') -ErrorText $skipReason | Out-Null
        return
    }
    $result = Publish-NewsTickerDraft -UserId $owner -Source scheduled
    if ($result.Success) {
        Send-TelegramMessage -ChatId $chat -Text (T 'news.later.done' $($at.ToLocalTime().ToString('HH:mm'))) -ReplyMarkup (Get-NewsTickerManagementKeyboard -ChatId $chat -UserId $owner)
        return
    }
    if ($script:NewsTickerDraft) {
        Clear-NewsTickerScheduleFields -Draft $script:NewsTickerDraft
        Save-NewsTickerDraft | Out-Null
    }
    $why = if ($result.Conflict) { (T 'news.later.conflict') } else { [string]$result.Error }
    Send-TelegramMessage -ChatId $chat -Text (T 'news.later.failed' $($at.ToLocalTime().ToString('HH:mm')) $why) -ReplyMarkup (Get-NewsTickerManagementKeyboard -ChatId $chat -UserId $owner)
    Write-BridgeExecutionRecord -Kind 'news' -Result 'failed' -Label (T 'news.later.label') -ErrorText $why | Out-Null
}

function Complete-NewsPublishAt {
    <# The typed time, read by the scheduling screen's own parser - one
       grammar for "when". #>
    param([long]$ChatId, [long]$UserId, [string]$Value)
    $state = Get-PendingState -ChatId $ChatId
    if (-not $state -or [string]$state.Mode -ne 'news_publish_at') { return }
    $moment = ConvertFrom-OperatorScheduleTime -Text ([string]$Value)
    if (-not $moment.Success) {
        Send-TelegramMessage -ChatId $ChatId -Text "❌ $([string](Get-JsonProp $moment 'Error'))" -ReplyMarkup (Get-CancelKeyboard)
        return
    }
    Clear-PendingState -ChatId $ChatId
    Complete-NewsPublishAtMoment -ChatId $ChatId -UserId $UserId -At ([datetimeoffset]$moment.ScheduledAt)
}

function Complete-NewsPublishAtMoment {
    param([long]$ChatId, [long]$UserId, [datetimeoffset]$At)
    $text = if (Set-NewsPublishAt -UserId $UserId -At $At) { (T 'news.later.set' $($At.ToLocalTime().ToString('yyyy-MM-dd HH:mm'))) } else { (T 'news.later.refused') }
    Send-TelegramMessage -ChatId $ChatId -Text $text -ReplyMarkup (Get-NewsTickerManagementKeyboard -ChatId $ChatId -UserId $UserId)
}

function Import-NewsSets {
    <# The saved sets, read at start; unreadable is empty and a log line. #>
    $script:NewsSets = [System.Collections.Generic.List[object]]::new()
    if (-not (Test-Path -LiteralPath $script:newsSetsFile) -and -not (Test-Path -LiteralPath "$script:newsSetsFile.bak")) { return }
    try {
        $storedSets = Read-ValidatedJsonState -Path $script:newsSetsFile
        foreach ($set in @(Get-JsonProp (Get-JsonProp $storedSets 'Data') 'Sets')) {
            $name = [string](Get-JsonProp $set 'Name')
            if ([string]::IsNullOrWhiteSpace($name)) { continue }
            $script:NewsSets.Add([pscustomobject]@{
                    Name = $name; Items = @(@(Get-JsonProp $set 'Items') | ForEach-Object { [string]$_ })
                    SavedBy = [long](Get-JsonProp $set 'SavedBy'); SavedAt = [string](Get-JsonProp $set 'SavedAt') })
        }
    }
    catch { Write-BridgeLog "Could not read news-sets.json: $(Protect-SensitiveText -Text $_.Exception.Message)" 'WARN' }
}

function Save-NewsSets {
    param([System.Collections.Generic.List[object]]$Sets = $script:NewsSets)
    $payload = [pscustomobject]@{ SchemaVersion = 1; Sets = @($Sets) }
    if (Write-BridgeValidatedJson -Path $script:newsSetsFile -Json ($payload | ConvertTo-Json -Depth 5)) { return $true }
    Write-BridgeLog "Could not write news-sets.json; the previous library is still saved" 'WARN'
    return $false
}

function Get-NormalizedNewsSetName {
    param([string]$Name)
    $clean = Get-CleanNewsItemText -Text $Name
    return $clean.Substring(0, [math]::Min($clean.Length, 40))
}

function Get-NewsSetRevision {
    param([Parameter(Mandatory)]$Set)
    $reviewed = [ordered]@{
        name = Get-JsonProp $Set 'Name'; items = @(Get-JsonProp $Set 'Items')
        by = Get-JsonProp $Set 'SavedBy'; at = Get-JsonProp $Set 'SavedAt'
    } | ConvertTo-Json -Compress
    return [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($reviewed)))
}

function Test-NewsSetReview {
    param([int]$Index, [string]$Revision)
    return $Index -ge 0 -and $Index -lt $script:NewsSets.Count -and $Revision -cmatch '^[A-F0-9]{20}$' -and
        (Get-NewsSetRevision -Set $script:NewsSets[$Index]).Substring(0, 20) -ceq $Revision
}

function Test-NewsSetManageAccess {
    param([Parameter(Mandatory)]$Set, [long]$ChatId, [long]$UserId)
    return [long](Get-JsonProp $Set 'SavedBy') -eq $UserId -or (Test-Admin -ChatId $ChatId -UserId $UserId)
}

function Save-NewsSetFromDraft {
    <#
        The owner's draft saved as a named set. Borrowed from the bulletin's
        library: a station running a normal ticker and an election one rebuilt
        one from the other by hand. A set of the same name is replaced, not
        doubled. Twenty at most - a library that is not pruned grows into a
        screen nobody reads.
    #>
    param([long]$UserId, [string]$Name, [int]$ReplaceIndex = -1, [long]$ChatId = $UserId)
    $draft = Get-NewsTickerDraft -UserId $UserId
    $clean = Get-NormalizedNewsSetName -Name $Name
    if (-not $draft -or -not $clean -or @($draft.Items).Count -eq 0) { return $false }
    if ($ReplaceIndex -ge $script:NewsSets.Count) { return $false }
    $existing = $ReplaceIndex
    if ($existing -ge 0) { $clean = [string]$script:NewsSets[$existing].Name }
    else {
        for ($i = 0; $i -lt $script:NewsSets.Count; $i++) { if ([string]$script:NewsSets[$i].Name -ceq $clean) { $existing = $i; break } }
    }
    if ($existing -lt 0 -and $script:NewsSets.Count -ge $script:NewsSetsMax) { return $false }
    $originalSaver = $UserId
    if ($existing -ge 0) {
        if (-not (Test-NewsSetManageAccess -Set $script:NewsSets[$existing] -ChatId $ChatId -UserId $UserId)) { return $false }
        $originalSaver = [long]$script:NewsSets[$existing].SavedBy
    }
    $set = [pscustomobject]@{ Name = $clean; Items = @($draft.Items | ForEach-Object { [string]$_ }); SavedBy = $originalSaver; SavedAt = (Get-Date).ToString('o') }
    $candidate = [System.Collections.Generic.List[object]]::new($script:NewsSets)
    if ($existing -ge 0) { $candidate[$existing] = $set } else { $candidate.Add($set) }
    if (-not (Save-NewsSets -Sets $candidate)) { return $false }
    $script:NewsSets = $candidate
    Add-AuditEntry (T 'news.sets.savedAudit' $clean $(@($set.Items).Count) $(Format-UserAuditActor -UserId $UserId))
    return $true
}

function Use-NewsSet {
    <# A set's headlines into the owner's draft, replacing what it holds. Air
       is not touched: publishing still goes through its review, which shows
       exactly what changes against the ticker on air. #>
    param([long]$UserId, [int]$Index)
    $draft = Get-NewsTickerDraft -UserId $UserId
    if (-not $draft -or $Index -lt 0 -or $Index -ge $script:NewsSets.Count) { return $false }
    $items = @($script:NewsSets[$Index].Items)
    $separator = [string](Get-Setting 'NewsItemSeparator')
    $roundTrip = ConvertFrom-NewsTickerText -Text (ConvertTo-NewsTickerText -Items $items -Separator $separator) -Separator $separator `
        -MaxItemLength (Get-SettingInt 'NewsMaxItemLength' 1) -MaxItems (Get-SettingInt 'NewsMaxItems' 1)
    if (-not $roundTrip.Success -or $roundTrip.Items.Count -ne $items.Count) { return $false }
    for ($rowIndex = 0; $rowIndex -lt $items.Count; $rowIndex++) {
        if (-not [string]::Equals($items[$rowIndex], $roundTrip.Items[$rowIndex], [StringComparison]::Ordinal)) { return $false }
    }
    return (Set-NewsTickerDraftItems -Draft $draft -Items $items)
}

function Remove-NewsSet {
    <# The saver's or an administrator's to delete. #>
    param([long]$ChatId, [long]$UserId, [int]$Index)
    if ($Index -lt 0 -or $Index -ge $script:NewsSets.Count) { return $false }
    if (-not (Test-NewsSetManageAccess -Set $script:NewsSets[$Index] -ChatId $ChatId -UserId $UserId)) { return $false }
    $name = [string]$script:NewsSets[$Index].Name
    $candidate = [System.Collections.Generic.List[object]]::new($script:NewsSets)
    $candidate.RemoveAt($Index)
    if (-not (Save-NewsSets -Sets $candidate)) { return $false }
    $script:NewsSets = $candidate
    Add-AuditEntry (T 'news.sets.deletedAudit' $name $(Format-UserAuditActor -UserId $UserId))
    return $true
}

function Show-NewsSetsScreen {
    <# The sets, paged: load into the draft, delete behind a confirmation,
       and save the draft as a new one. #>
    param([long]$ChatId, [long]$UserId, [int]$Page = 0, [int]$MessageId = 0, [int]$ConfirmDelete = -1)
    $mine = Get-NewsTickerDraft -UserId $UserId
    $draftToken = if ($mine) { (Get-NewsTickerDraftRevision -Draft $mine).Substring(0, 20) } else { '' }
    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add((T 'news.sets.title' $script:NewsSets.Count $script:NewsSetsMax))
    if (-not $mine) { $lines.Add((T 'news.sets.needDraft')) }
    $rows = @()
    $window = Get-BridgePageWindow -ItemCount $script:NewsSets.Count -Page $Page -PageSize 8
    if ($window.EndIndex -ge $window.StartIndex) {
        foreach ($i in $window.StartIndex..$window.EndIndex) {
            $set = $script:NewsSets[$i]
            $token = (Get-NewsSetRevision -Set $set).Substring(0, 20)
            $canManage = Test-NewsSetManageAccess -Set $set -ChatId $ChatId -UserId $UserId
            $lines.Add("$($i + 1). $([string]$set.Name) — $(@($set.Items).Count)")
            if ($canManage -and $ConfirmDelete -eq $i) {
                $rows += , @( @{ text = (T 'news.sets.deleteYes' $([string]$set.Name)); callback_data = "news:setdel:${i}:$token"; style = 'danger' }, @{ text = (T 'reply.cancelWord'); callback_data = "news:setsp:$($window.Page)" } )
                continue
            }
            $line = @()
            if ($mine) { $line += @{ text = (T 'news.sets.load' ($i + 1)); callback_data = "news:setload:${i}:${token}:$draftToken" } }
            if ($canManage) { $line += @{ text = '🗑'; callback_data = "news:setdelask:${i}:$token" } }
            if ($line.Count) { $rows += , $line }
        }
    }
    $pager = @(Get-BridgePagerButtons -Window $window -Prefix 'news:setsp')
    if ($pager.Count -gt 0) { $rows += , $pager }
    if ($mine) { $rows += , @( @{ text = (T 'news.sets.save'); callback_data = "news:setsave:$draftToken" } ) }
    $rows += , @( @{ text = (T 'news.backToManage'); callback_data = 'news:refresh' } )
    $markup = @{ inline_keyboard = $rows }
    $text = $lines -join "`n"
    if ($MessageId -gt 0 -and (Edit-TelegramMessageText -ChatId $ChatId -MessageId $MessageId -Text $text -ReplyMarkup $markup)) { return }
    Send-TelegramMessage -ChatId $ChatId -Text $text -ReplyMarkup $markup
}

function Complete-NewsSetName {
    param([long]$ChatId, [long]$UserId, [string]$Value)
    $state = Get-PendingState -ChatId $ChatId
    if (-not $state -or [string]$state.Mode -ne 'news_set_name') { return }
    Clear-PendingState -ChatId $ChatId
    $text = if ((Test-NewsTickerConfirmation -UserId $UserId -Token ([string](Get-JsonProp $state 'DraftToken'))) -and
        (Save-NewsSetFromDraft -ChatId $ChatId -UserId $UserId -Name $Value)) { (T 'news.sets.saved') }
    else { (T 'news.sets.saveRefused' $script:NewsSetsMax) }
    Send-TelegramMessage -ChatId $ChatId -Text $text
    Show-NewsSetsScreen -ChatId $ChatId -UserId $UserId
}

function Show-NewsPausedScreen {
    <# The shelf: each paused headline with a button to bring it back. #>
    param([long]$ChatId, [int]$MessageId = 0, [int]$Page = 0)
    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add((T 'news.paused.title' $script:NewsPaused.Count))
    $rows = @()
    # Paged, because the shelf grows with whatever nobody brings back.
    $window = Get-BridgePageWindow -ItemCount $script:NewsPaused.Count -Page $Page -PageSize 10
    if ($window.EndIndex -ge $window.StartIndex) {
        foreach ($i in $window.StartIndex..$window.EndIndex) {
            $lines.Add("$($i + 1). $(Get-NewsScreenLine -Text $script:NewsPaused[$i])")
            $rows += , @( @{ text = (T 'news.paused.resume' ($i + 1)); callback_data = "news:unpause:${i}:$(Get-NewsPausedEntryToken -Index $i)" } )
        }
    }
    $pager = @(Get-BridgePagerButtons -Window $window -Prefix 'news:pausedp')
    if ($pager.Count -gt 0) { $rows += , $pager }
    $rows += , @( @{ text = (T 'news.backToManage'); callback_data = 'news:refresh' } )
    $markup = @{ inline_keyboard = $rows }
    $text = $lines -join "`n"
    if ($MessageId -gt 0 -and (Edit-TelegramMessageText -ChatId $ChatId -MessageId $MessageId -Text $text -ReplyMarkup $markup)) { return }
    Send-TelegramMessage -ChatId $ChatId -Text $text -ReplyMarkup $markup
}

function Show-NewsTickerItemScreen { param([long]$ChatId,[long]$UserId,[int]$Index,[int]$MessageId=0)
    <# One message per news item: full text in the body, move/edit/delete
       buttons carrying the item's CURRENT index. Re-rendered in place after
       every move so the buttons can never point at a stale index. #>
    $draft=Get-NewsTickerDraft -UserId $UserId;if(-not $draft -or $Index -lt 0 -or $Index -ge @($draft.Items).Count){return}
    $count=@($draft.Items).Count
    # The arrows are disabled rather than hidden at the ends: a row that loses
    # a button changes width, and the screen appears to shift under the thumb
    # between one item and the next.
    $up = if ($Index -gt 0) { New-BridgeButton -Text (T 'news.moveUp') -CallbackData "news:iup:$Index" }
          else { New-BridgeButton -Text (T 'news.moveUp') -Disabled }
    $down = if ($Index -lt ($count - 1)) { New-BridgeButton -Text (T 'news.moveDown') -CallbackData "news:idown:$Index" }
            else { New-BridgeButton -Text (T 'news.moveDown') -Disabled }
    $rows=@(,@($up,$down))
    $rows+=,@((New-BridgeButton -Text (T 'news.edit') -CallbackData "news:edit:$Index"),
        (New-BridgeButton -Text (T 'common.delete') -CallbackData "news:delask:$Index" -Style 'danger'))
    $revisionToken = (Get-NewsTickerDraftRevision -Draft $draft).Substring(0, 20)
    $rows+=,@((New-BridgeButton -Text (T 'news.pause') -CallbackData "news:pause:${Index}:$revisionToken"))
    $rows+=,@(@{text=(T 'news.backToOrder');callback_data='news:list'})
    $text=(T 'news.headlineOf' $($Index+1) ${count} $($draft.Items[$Index]))
    if($MessageId-gt 0 -and (Edit-TelegramMessageText -ChatId $ChatId -MessageId $MessageId -Text $text -ReplyMarkup @{inline_keyboard=$rows})){return}
    Send-TelegramMessage -ChatId $ChatId -Text $text -ReplyMarkup @{inline_keyboard=$rows}
}

function Get-NewsListLayout {
    <# How the reorder screen renders one item:
         text    - the headline in the message body, a compact button row.
         stacked - the headline on its own button, controls on the row under it.
         inline  - the headline in the row beside its controls.
         compact - one numbered button per item, controls in the item screen;
                   the only shape that fits thirty items on one screen.
       Telegram splits a row's width equally between its buttons, so inline
       gives a headline a quarter of the screen; it stays available because
       it is the most compact of the three. #>
    $layout = [string](Get-Setting 'NewsListLayout')
    if ($layout -notin @('text', 'stacked', 'inline', 'compact')) { return 'text' }
    return $layout
}

function Get-NewsTickerPageSize {
    <#
        How many items one screen of the reorder list may carry.

        NewsListPaged off means "one long list", but that is a cap and not a
        promise: Telegram rejects an over-large keyboard outright, and a
        rejected edit looks exactly like a list that will not update - which
        is how a 38-item draft came to read as "the last items are missing".
        The long list therefore runs to the button budget and still pages
        beyond it, rather than reviving the bug paging was added to fix.

        One helper rather than the same arithmetic in the keyboard, the text
        and the page count: three copies were three chances to disagree about
        where a page ends.
    #>
    # Telegram's practical ceiling is around a hundred buttons. Staying well
    # under it leaves room for the navigation row and the add/back row.
    $buttonBudget = 90
    $perItem = switch (Get-NewsListLayout) { 'stacked' { 5 } 'compact' { 1 } default { 4 } }
    $maxItems = [math]::Max(3, [math]::Floor(($buttonBudget - 5) / $perItem))
    # Compact could fit eighty-five buttons, but every one of them also needs
    # a readable line in the message above, and eighty-five lines share the
    # message budget down to nothing. Forty keeps a line worth reading.
    if ($perItem -eq 1) { $maxItems = [math]::Min($maxItems, 40) }

    if (-not (Get-Setting 'NewsListPaged')) { return $maxItems }
    return [math]::Max(3, [math]::Min($maxItems, (Get-SettingInt 'NewsListPageSize' 10)))
}

function Get-NewsTickerPageCount { param([long]$UserId)
    $draft = Get-NewsTickerDraft -UserId $UserId
    if (-not $draft) { return 1 }
    return [math]::Max(1, [math]::Ceiling(@($draft.Items).Count / (Get-NewsTickerPageSize)))
}

function Get-NewsTickerReorderKeyboard { param([long]$UserId, [int]$Page = 0)
    <#
        One row per item on the current page: the numbered label opens the
        editor, arrows move it, the bin deletes it.

        Paginated because Telegram refuses an over-large keyboard outright. A
        38-item draft rendered 152 buttons; the edit was rejected, the resend
        was rejected for the same reason, and the operator simply saw a list
        that would not update - which reads as "the last items are missing".
        Indexes stay absolute, so every move and delete callback is unchanged
        by paging.
    #>
    $draft = Get-NewsTickerDraft -UserId $UserId
    $rows = @()
    if (-not $draft) {
        $rows += , @(@{text=(T 'news.noDraftOfYoursShort'); callback_data='news:refresh'})
        $rows += , @(@{text=(T 'news.backToManage'); callback_data='news:refresh'})
        return @{inline_keyboard=$rows}
    }

    $count = @($draft.Items).Count
    $size = Get-NewsTickerPageSize
    $pages = [math]::Max(1, [math]::Ceiling($count / $size))
    if ($Page -lt 0) { $Page = 0 }
    if ($Page -ge $pages) { $Page = $pages - 1 }
    $first = $Page * $size
    $last = [math]::Min($count - 1, $first + $size - 1)
    $stackedMax = [math]::Max(8, (Get-SettingInt 'NewsListStackedLabelLength' 8))
    $inlineMax = [math]::Max(8, (Get-SettingInt 'NewsListLabelLength' 8))
    $layout = Get-NewsListLayout
    $numbers = @()

    for ($i = $first; $i -le $last; $i++) {
        if ($layout -eq 'stacked') {
            # Telegram gives a button no colour, border or spacing, so the
            # only way to say "these four belong to that headline" is the
            # label itself: the number rides on every control, and the marker
            # alternates so consecutive items read as separate bands.
            $number = $i + 1
            $marker = if ($i % 2 -eq 0) { '▪️' } else { '▫️' }
            $fullLabel = "$marker $number. $($draft.Items[$i])"
            if ($fullLabel.Length -gt $stackedMax) { $fullLabel = $fullLabel.Substring(0, $stackedMax - 1) + '…' }
            $rows += , @(@{text=$fullLabel; callback_data="news:item:$i"})
            $controls = @()
            if ($i -gt 0) { $controls += , (New-BridgeButton -Text "⬆️ $number" -CallbackData "news:up:$i") }
            if ($i -lt ($count - 1)) { $controls += , (New-BridgeButton -Text "⬇️ $number" -CallbackData "news:down:$i") }
            $controls += , (New-BridgeButton -Text "✏️ $number" -CallbackData "news:edit:$i")
            $controls += , (New-BridgeButton -Text "🗑 $number" -CallbackData "news:delask:$i" -Style 'danger')
            $rows += , @($controls)
            continue
        }
        if ($layout -eq 'compact') {
            # One button per item is what makes thirty of them fit: the
            # controls live in the item screen the number opens, and the
            # headline itself is in the message text above.
            $numbers += , @{text="$($i + 1)"; callback_data="news:item:$i"}
            if ($numbers.Count -eq 5) { $rows += , @($numbers); $numbers = @() }
            continue
        }
        if ($layout -eq 'inline') {
            $label = "$($i + 1). $($draft.Items[$i])"
            if ($label.Length -gt $inlineMax) { $label = $label.Substring(0, $inlineMax - 1) + '…' }
            $row = @()
            if ($i -gt 0) { $row += , (New-BridgeButton -Text '⬆️' -CallbackData "news:up:$i") }
            $row += , (New-BridgeButton -Text $label -CallbackData "news:item:$i")
            if ($i -lt ($count - 1)) { $row += , (New-BridgeButton -Text '⬇️' -CallbackData "news:down:$i") }
            $row += , (New-BridgeButton -Text '🗑' -CallbackData "news:delask:$i" -Style 'danger')
            $rows += , @($row)
            continue
        }

        # The headline is in the message text above, not in this button.
        # Telegram splits a row's width equally between its buttons, so a
        # headline sharing a row with three controls only ever got a quarter
        # of the screen and wrapped into three lines. And the row kept a
        # fixed four buttons: dropping the arrow at either end gave those two
        # rows a third of the width each and made them render taller than the
        # rest, which is what read as items of different sizes.
        #
        # The two end placeholders are real disabled buttons now (Bot API
        # 10.3) instead of a live callback pointing at a no-op handler: the
        # first item's ⬆️ and the last item's ⬇️ were pressable, answered,
        # and did nothing, which is indistinguishable from a bridge that
        # dropped the press. 'news:noop' is still routed - buttons live on in
        # messages Telegram already delivered.
        $row = @()
        $row += , (New-BridgeButton -Text "$($i + 1)" -CallbackData "news:item:$i")
        if ($i -gt 0) { $row += , (New-BridgeButton -Text '⬆️' -CallbackData "news:up:$i") }
        else { $row += , (New-BridgeButton -Text '▫️' -Disabled) }
        if ($i -lt ($count - 1)) { $row += , (New-BridgeButton -Text '⬇️' -CallbackData "news:down:$i") }
        else { $row += , (New-BridgeButton -Text '▫️' -Disabled) }
        $row += , (New-BridgeButton -Text '🗑' -CallbackData "news:delask:$i" -Style 'danger')
        $rows += , @($row)
    }

    if ($numbers.Count -gt 0) { $rows += , @($numbers) }

    if ($pages -gt 1) {
        $nav = @()
        if ($Page -gt 0) { $nav += , @{text=(T 'news.prev'); callback_data="news:list:$($Page - 1)"} }
        $nav += , @{text=(T 'news.page' $($Page + 1) $pages); callback_data="news:list:$Page"}
        if ($Page -lt ($pages - 1)) { $nav += , @{text=(T 'news.next'); callback_data="news:list:$($Page + 1)"} }
        $rows += , @($nav)
    }
    $rows += , @(@{text=(T 'news.addItem'); callback_data='news:add'}, @{text=(T 'news.backToManage'); callback_data='news:refresh'})
    return @{inline_keyboard=$rows}
}

function Get-NewsListEscapedLine {
    <#
        One listing line, escaped, guaranteed to fit MaxLength AFTER escaping.

        Shortening the raw headline and escaping the result - rather than
        escaping and then cutting - is the whole point: cutting escaped text
        can land inside '&amp;' and leave '&am', which is not an entity, and
        Telegram rejects the entire message rather than the one line.

        The loop shrinks in proportion to the overshoot, so it converges in a
        step or two even for a headline that is nothing but ampersands.
    #>
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Item, [Parameter(Mandatory)][int]$MaxLength)
    $raw = $Item
    $ellipsis = ''
    if ($raw.Length -gt $MaxLength) { $raw = $raw.Substring(0, $MaxLength - 1); $ellipsis = '…' }
    $escaped = ConvertTo-TelegramHtmlText -Text $raw
    while (($escaped.Length + $ellipsis.Length) -gt $MaxLength -and $raw.Length -gt 1) {
        $keep = [math]::Floor($raw.Length * ($MaxLength - 1) / $escaped.Length)
        if ($keep -ge $raw.Length) { $keep = $raw.Length - 1 }
        $raw = $raw.Substring(0, [math]::Max(1, $keep))
        $escaped = ConvertTo-TelegramHtmlText -Text $raw
        $ellipsis = '…'
    }
    return "$escaped$ellipsis"
}

function Get-NewsTickerReorderText { param([long]$UserId, [int]$Page = 0)
    $draft = Get-NewsTickerDraft -UserId $UserId
    if (-not $draft) { return "$(T news.orderHeading)`n`n$(T news.noDraftWarning)" }

    $count = @($draft.Items).Count
    $size = Get-NewsTickerPageSize
    $pages = [math]::Max(1, [math]::Ceiling($count / $size))
    if ($Page -lt 0) { $Page = 0 }
    if ($Page -ge $pages) { $Page = $pages - 1 }
    $first = $Page * $size + 1
    $last = [math]::Min($count, $first + $size - 1)

    $lines = [System.Collections.Generic.List[string]]::new()
    # Sent with parse_mode=HTML, so every literal < > & below must already be
    # escaped and every headline must go through ConvertTo-TelegramHtmlText.
    $lines.Add((T 'news.orderTitle'))
    $lines.Add((T 'news.headlines' $count))
    if ($pages -gt 1) { $lines.Add((T 'news.showing' $first $last $($Page + 1) $pages)) }
    # Said plainly, because the operator asked for one long list and is
    # getting pages anyway: the reason is Telegram's limit, not the setting
    # being ignored.
    if ($pages -gt 1 -and -not (Get-Setting 'NewsListPaged')) {
        $lines.Add((T 'news.longListLimit' $size))
    }
    $layout = Get-NewsListLayout
    if ($layout -in @('text', 'compact')) {
        # Here rather than in a button: a button shares its row's width with
        # the controls beside it, while this line has the whole message and
        # wraps by itself. Capped so a long draft cannot push the message
        # past what Telegram will send.
        $items = @($draft.Items)
        # The budget is measured AFTER escaping, and against the bridge's own
        # send limit rather than a number of its own. Escaping only ever grows
        # text - one '&' becomes five characters - so a page of headlines like
        # "AT&T" measured before escaping came out at 6000 characters against
        # a 3500 limit, split into two chunks, and lost its parse mode: the
        # operator got '<b>' and '<blockquote expandable>' as visible text.
        # 900 leaves room for the heading, the hint and the quotation tags.
        $pageBudget = [math]::Max(400, $script:TelegramTextLimit - 900)
        $lineMax = [math]::Min(
            [math]::Max(40, (Get-SettingInt 'NewsListLabelLength' 8)),
            [math]::Max(40, [math]::Floor($pageBudget / $size)))
        $lines.Add('')
        # An expandable block quotation (Bot API 7.6) collapses the listing to
        # a few lines with a "show more" of Telegram's own, so a forty-item
        # page no longer pushes its own keyboard off the screen. The character
        # budget still applies: expandable governs height, not length.
        $body = [System.Collections.Generic.List[string]]::new()
        for ($i = $first; $i -le $last; $i++) {
            $body.Add("<b>$i.</b> $(Get-NewsListEscapedLine -Item ([string]$items[$i - 1]) -MaxLength $lineMax)")
        }
        $lines.Add("<blockquote expandable>$($body -join "`n")</blockquote>")
    }

    $lines.Add('')
    $lines.Add($(switch ($layout) {
                'stacked' { (T 'news.orderHintStacked') }
                'inline'  { (T 'news.orderHintInline') }
                'compact' { (T 'news.orderHintCompact') }
                default   { (T 'news.orderHintNumbers') }
            }))
    return ($lines -join "`n")
}

function Get-NewsDraftDiff {
    <#
        What publishing this draft would change, item by item.

        The publish confirmation said "3 items will be replaced", which is a
        count, not a decision: it does not say whether three were reworded or
        three were thrown away and three new ones written. Comparing the two
        lists says which.
    #>
    param([AllowNull()][object[]]$Draft, [AllowNull()][object[]]$Live)
    $draftItems = @(@($Draft) | ForEach-Object { [string]$_ })
    $liveItems = @(@($Live) | ForEach-Object { [string]$_ })
    return [pscustomobject]@{
        Added = @($draftItems | Where-Object { $liveItems -notcontains $_ })
        Removed = @($liveItems | Where-Object { $draftItems -notcontains $_ })
        Kept = @($draftItems | Where-Object { $liveItems -contains $_ })
    }
}

function Get-NewsTickerReorderBlocks {
    <#
        The reorder screen as a table.

        The headline and its controls have been apart since 6.9.3 - the text
        in the message body, the buttons underneath - because a button that
        shares a row's width with three others gets a quarter of the screen.
        A table puts the order back in front of the eye as an order: a
        numbered column reads as a running order, which is what this list is.

        The length column is new and is the reason the table earns its place:
        the ticker enforces NewsMaxItemLength and an editor had no way to see
        which headline was near it until the publish was refused.
    #>
    param([long]$UserId, [int]$Page = 0)
    $draft = Get-NewsTickerDraft -UserId $UserId
    if (-not $draft) {
        return @(
            @{ type = 'heading'; text = (T 'news.orderHeading'); size = 3 }
            @{ type = 'paragraph'; text = (T 'news.noDraftWarning') }
        )
    }
    $items = @($draft.Items)
    $count = $items.Count
    $size = Get-NewsTickerPageSize
    $pages = [math]::Max(1, [math]::Ceiling($count / $size))
    if ($Page -lt 0) { $Page = 0 }
    if ($Page -ge $pages) { $Page = $pages - 1 }
    $first = $Page * $size + 1
    $last = [math]::Min($count, $first + $size - 1)
    $max = Get-SettingInt 'NewsMaxItemLength' 1

    $blocks = @(@{ type = 'heading'; text = (T 'news.draftOrder' $count); size = 3 })
    if ($pages -gt 1) {
        $blocks += @{ type = 'paragraph'; text = (T 'news.showing2' $first $last $($Page + 1) $pages) }
    }

    $lineMax = [math]::Max(40, (Get-SettingInt 'NewsListLabelLength' 8))
    $cells = @(, @(
            @{ text = '#'; is_header = $true }
            @{ text = (T 'news.col.item'); is_header = $true }
            @{ text = (T 'news.chars'); is_header = $true }
        ))
    for ($i = $first; $i -le $last; $i++) {
        $item = [string]$items[$i - 1]
        $shown = if ($item.Length -gt $lineMax) { $item.Substring(0, $lineMax - 1) + '…' } else { $item }
        # Marked rather than merely counted: a number the editor has to
        # compare against a setting they cannot see is not a warning.
        $length = if ($max -gt 0 -and $item.Length -gt ($max * 0.9)) { "⚠️ $($item.Length)" } else { [string]$item.Length }
        $cells += , @(@{ text = [string]$i }, @{ text = $shown }, @{ text = $length })
    }
    $blocks += @{ type = 'table'; cells = $cells; is_striped = $true; is_compact = $true; is_bordered = $true }

    # What is on air right now, under the draft rather than behind a preview
    # button. Deciding whether a draft is ready means comparing it with what
    # it would replace, and that took a round trip through 👁 معاينة and back.
    $snapshot = Get-NewsTickerConfiguredSnapshot
    if ($snapshot.Success) {
        $live = @($snapshot.Items)
        $diff = Get-NewsDraftDiff -Draft $items -Live $live
        $summary = (T 'news.onAirNowCount' $($live.Count) $($diff.Added.Count) $($diff.Removed.Count))
        $inner = @()
        foreach ($line in $diff.Added) { $inner += @{ type = 'paragraph'; text = "➕ $line" } }
        foreach ($line in $diff.Removed) { $inner += @{ type = 'paragraph'; text = "➖ $line" } }
        if ($inner.Count -eq 0) { $inner = @(@{ type = 'paragraph'; text = (T 'news.noDifference') }) }
        $blocks += @{ type = 'details'; summary = $summary; blocks = $inner }
    }

    $blocks += @{ type = 'paragraph'; text = $(switch (Get-NewsListLayout) {
                'stacked' { (T 'news.orderHintStacked') }
                'inline' { (T 'news.orderHintInline') }
                'compact' { (T 'news.orderHintCompact') }
                default { (T 'news.orderHintNumbers') }
            }) }
    return $blocks
}

function Get-NewsPublishReviewBlocks {
    <#
        The publish confirmation, as what would actually change.

        "3 items will be replaced" is a count. An editor about to put copy on
        air is deciding whether these are the right words, and for that they
        need the words.
    #>
    param([long]$UserId)
    $draft = Get-NewsTickerDraft -UserId $UserId
    if (-not $draft) { return @() }
    $snapshot = Get-NewsTickerConfiguredSnapshot
    if (-not $snapshot.Success) { return @() }
    $diff = Get-NewsDraftDiff -Draft @($draft.Items) -Live @($snapshot.Items)

    $blocks = @(@{ type = 'heading'; text = (T 'news.reviewPublishButton'); size = 3 })
    $blocks += @{ type = 'paragraph'
        text = (T 'news.draftVsAir' $(@($draft.Items).Count) $(@($snapshot.Items).Count) $($diff.Added.Count) $($diff.Removed.Count)) }
    if ($diff.Added.Count -eq 0 -and $diff.Removed.Count -eq 0) {
        $blocks += @{ type = 'paragraph'; text = (T 'news.noChangeOnPublish') }
        return $blocks
    }
    # Replacing a full ticker is every old item removed and every new one
    # added: two rows per headline, and a station's strip runs to forty of
    # them. Capped like the reports, additions first - they are what is about
    # to go on air.
    $changes = @(
        @($diff.Added | ForEach-Object { @{ Mark = '➕'; Line = [string]$_ } })
        @($diff.Removed | ForEach-Object { @{ Mark = '➖'; Line = [string]$_ } })
    )
    # -Items keeps the newest; here the front of the list is what matters, so
    # the list is reversed into it and back out again.
    $trimmed = Select-RichTableRows -Items @($changes)[($changes.Count - 1)..0]
    $shown = @($trimmed.Rows)
    if ($shown.Count -gt 1) { $shown = @($shown[($shown.Count - 1)..0]) }
    $cells = @(, @(@{ text = ''; is_header = $true }, @{ text = (T 'news.col.item'); is_header = $true }))
    foreach ($change in $shown) { $cells += , @(@{ text = $change.Mark }, @{ text = $change.Line }) }
    $blocks += @{ type = 'table'; cells = $cells; is_striped = $true; is_compact = $true; is_bordered = $true }
    $note = Get-RichTableTrimNote -Hidden ([int]$trimmed.Hidden) -Shown $shown.Count
    if ($note) { $blocks += @{ type = 'paragraph'; text = $note } }
    if ($diff.Kept.Count -gt 0) {
        $blocks += @{ type = 'details'; summary = (T 'news.noChange' $($diff.Kept.Count))
            blocks = @($diff.Kept | ForEach-Object { @{ type = 'paragraph'; text = "· $_" } }) }
    }
    return $blocks
}

function Show-NewsTickerReorderScreen { param([long]$ChatId,[long]$UserId,[int]$MessageId=0,[int]$Page=0)
    <# Edits the originating message when possible so repeated ⬆️/⬇️ presses
       reuse a single message instead of flooding the chat with stale lists. #>
    $kb = Get-NewsTickerReorderKeyboard -UserId $UserId -Page $Page
    # Blocks first, edited in place exactly as the text version is, so
    # repeated ⬆️/⬇️ presses still reuse one message.
    #
    # Not built at all once rich sending is known to be refused: this screen
    # re-renders on every arrow press and the block version reads the on-air
    # file to compare against it, which is work nobody would see.
    if (-not $script:RichMessagesUnavailable) {
        $blocks = Get-NewsTickerReorderBlocks -UserId $UserId -Page $Page
        if ($MessageId -gt 0) {
            if (Edit-TelegramRichMessage -ChatId $ChatId -MessageId $MessageId -Blocks $blocks -ReplyMarkup $kb) { return }
        }
        elseif (Send-TelegramRichMessage -ChatId $ChatId -Blocks $blocks -ReplyMarkup $kb) { return }
    }
    $text=Get-NewsTickerReorderText -UserId $UserId -Page $Page
    if($MessageId-gt 0 -and (Edit-TelegramMessageText -ChatId $ChatId -MessageId $MessageId -Text $text -ReplyMarkup $kb -ParseMode 'HTML')){return}
    Send-TelegramMessage -ChatId $ChatId -Text $text -ReplyMarkup $kb -ParseMode 'HTML'
}

function Get-NewsTickerReviewToken {
    param([string]$Value)
    return [Convert]::ToHexString([Security.Cryptography.HMACSHA256]::HashData(
            $script:NewsTickerBackupReviewKey, [Text.Encoding]::UTF8.GetBytes($Value)))
}

function Get-NewsTickerBackupReview {
    param([Parameter(Mandatory)]$File, [long]$Actor)
    $path = [string](Get-Setting 'NewsFilePath')
    $separator = [string](Get-Setting 'NewsItemSeparator')
    if (-not $path -or -not $separator -or ($File.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return }
    $limits = @{ Separator = $separator; MaxItemLength = Get-SettingInt 'NewsMaxItemLength' 1; MaxItems = Get-SettingInt 'NewsMaxItems' 1 }
    $saved = Get-NewsTickerSnapshot -Path $File.FullName @limits -MaximumBytes 8MB
    $current = Get-NewsTickerSnapshot -Path $path @limits -MaximumBytes 8MB -RetainInvalidHash
    if (-not $saved.Success -or -not $saved.Exists -or (-not $current.Success -and -not $current.Hash)) { return }
    $draft = Get-NewsTickerDraft
    $scheduled = Get-NewsPublishAt -Draft $draft
    $scheduleRevision = if ($scheduled) { Get-NewsTickerDraftRevision -Draft $draft } else { '' }
    $reviewed = ConvertTo-Json -Compress -InputObject @(
        'restore', $Actor, $File.FullName, $path, $current.Hash, $saved.Hash, $separator, $limits.MaxItemLength, $limits.MaxItems, $scheduleRevision
    )
    $identical = $current.Success -and [string]::Equals(($current.Items -join "`u{001F}"), ($saved.Items -join "`u{001F}"), [StringComparison]::Ordinal)
    return @{
        Path = $path; ExpectedHash = $current.Hash; Limits = $limits
        Preview = @{
            review = Get-NewsTickerReviewToken $reviewed
            items = @($saved.Items); currentItems = @($current.Items); currentReadable = $current.Success; identical = $identical
            savedAt = ([datetimeoffset]$File.LastWriteTimeUtc).ToUnixTimeMilliseconds(); cancelsSchedule = [bool]$scheduled
        }
    }
}

function Invoke-NewsTickerReviewedPublish {
    param([Parameter(Mandatory)][hashtable]$Plan, [long]$Actor, $SheetSummary, [string]$SheetOperatorName = '')
    $previousDraft = Get-NewsTickerDraft
    if ($Plan.Preview.cancelsSchedule) {
        $draft = Copy-NewsTickerDraft -Draft $previousDraft
        Clear-NewsTickerScheduleFields -Draft $draft
        if (-not (Save-NewsTickerDraft -Draft $draft)) { return 'ticker_backup_save_failed' }
        $script:NewsTickerDraft = $draft
    }
    # Use the captured backup contents, even if the backup file changes
    # after the comparison. The publisher rechecks the destination hash.
    $limits = $Plan.Limits
    $errorCode = 'ticker_backup_save_failed'
    $result = $null
    try {
        $result = Publish-NewsTickerFile -Path $Plan.Path -Items $Plan.Preview.items -ExpectedHash $Plan.ExpectedHash @limits `
            -BackupDirectory $script:newsBackupDirectory -BackupKeepFiles (Get-SettingInt 'NewsBackupKeepFiles' 1)
    }
    catch { Write-BridgeLog 'Reviewed ticker publication could not complete.' 'WARN' }
    if ($result -and $result.Success) {
        if ($SheetSummary) {
            try {
                Add-AuditEntry (T 'news.publishedFromSheetAudit' $(Format-UserAuditActor -UserId $Actor) $SheetSummary.Total)
                Write-NewsPublishRecord -UserId $Actor -ItemCount $SheetSummary.Total -Source sheet
                Send-NewsSheetNotice -Text (Get-NewsSheetNoticeText -Summary $SheetSummary -Trigger manual -UserId $Actor -SheetOperatorName $SheetOperatorName) -Deferred
            }
            catch { Write-BridgeLog 'The ticker was published from the sheet; recording its notice failed.' 'WARN' }
        }
        else { Add-AuditEntry (T 'cb.tickerRestoreAudit' $(Format-UserAuditActor -UserId $Actor)) }
        return ''
    }
    if ($result -and $result.Conflict) { $errorCode = 'ticker_backup_stale' }
    if ($Plan.Preview.cancelsSchedule) {
        if (Save-NewsTickerDraft -Draft $previousDraft) { $script:NewsTickerDraft = $previousDraft }
        else {
            Write-BridgeLog 'Ticker restore failed and the cancelled publication time could not be reinstated.' 'WARN'
            return 'ticker_backup_schedule_cancelled'
        }
    }
    return $errorCode
}

function Test-NewsTickerBackupAccess {
    param([long]$ChatId, [long]$UserId)
    return (Test-Admin -ChatId $ChatId -UserId $UserId) -or [bool](Get-Setting 'AllowOperatorsRestoreNews')
}

function Get-NewsTickerBackupFiles {
    <#
        The saved copies, newest first. One reader for the list, the keyboard
        AND the restore, so line 3 in the text is the copy button 3 restores.

        The cap is NewsBackupKeepFiles, which is also what prunes the folder,
        because the two are the same promise seen from two ends. It used to be
        a hard-coded ten while the setting defaulted to twenty: the bridge kept
        twenty copies, offered ten, and an editor reading "كم نسخة يُحتفظ بها
        = 20" could not reach half of what the disk held.
    #>
    return @(Get-ChildItem -LiteralPath $script:newsBackupDirectory -File -Filter '*.txt' -ErrorAction SilentlyContinue |
            Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) } |
            Sort-Object LastWriteTimeUtc, Name -Descending | Select-Object -First (Get-SettingInt 'NewsBackupKeepFiles' 1))
}

function Get-NewsTickerBackupByIndex {
    <#
        The saved copy a button names, or $null when the index names none.

        PowerShell reads a negative index from the END of the array, so a
        bounds check that tests only the upper end does not fail on a bad
        index - it restores the OLDEST copy onto the live ticker. The same
        shape was fixed in the template presets; this path is worse, because
        AllowOperatorsRestoreNews opens it beyond administrators.
    #>
    param([int]$Index)
    $files = @(Get-NewsTickerBackupFiles)
    if ($Index -lt 0 -or $Index -ge $files.Count) { return $null }
    return $files[$Index]
}

function Get-NewsTickerBackupsText {
    <#
        Which saved copy is which.

        The screen was one line - (T 'news.pickBackup') - over
        buttons carrying a timestamp each. A timestamp does not say what is
        in that copy, and the press puts its text on air; how many items it
        holds is what an editor recognises a copy by, next to how long ago it
        was saved.
    #>
    param([int]$Page = 0)
    $files = @(Get-NewsTickerBackupFiles)
    $window = Get-BridgePageWindow -ItemCount $files.Count -Page $Page -PageSize 8
    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add((T 'news.backupsTitle'))
    if ($files.Count -eq 0) {
        $lines.Add((T 'news.noBackups'))
        return ($lines -join "`n")
    }
    $lines.Add((T 'news.backupCount' $($files.Count)))
    $lines.Add('')
    $separator = [string](Get-Setting 'NewsItemSeparator')
    for ($i = $window.StartIndex; $i -le $window.EndIndex; $i++) {
        $file = $files[$i]
        $age = [int]([math]::Max(0, ((Get-Date) - $file.LastWriteTime).TotalMinutes))
        $count = ''
        try {
            $text = Get-Content -LiteralPath $file.FullName -Raw -ErrorAction Stop
            $parsed = ConvertFrom-NewsTickerText -Text $text -Separator $separator `
                -MaxItemLength (Get-SettingInt 'NewsMaxItemLength' 1) -MaxItems (Get-SettingInt 'NewsMaxItems' 1)
            $count = (T 'news.headlineCount' $(@($parsed.Items).Count))
        }
        catch { $count = (T 'news.backupUnreadable') }
        $lines.Add("$($i + 1). <code>$($file.LastWriteTime.ToString('yyyy-MM-dd HH:mm'))</code>$count")
        $lines.Add((T 'news.indented' $(if ($age -lt 1) { (T 'news.savedNow') } else { (T 'news.ago' $(Format-DurationMinutes -Minutes $age)) })))
    }
    $lines.Add('')
    $lines.Add((T 'news.restoreNote'))
    return ($lines -join "`n")
}

function Get-NewsTickerBackupsKeyboard {
    param([int]$Page = 0)
    $rows = @(); $files = @(Get-NewsTickerBackupFiles)
    $window = Get-BridgePageWindow -ItemCount $files.Count -Page $Page -PageSize 8
    if ($files.Count -gt 0) {
        for ($i = $window.StartIndex; $i -le $window.EndIndex; $i++) {
            $token = (Get-NewsTickerReviewToken "file:$($files[$i].FullName)").Substring(0, 20)
            $rows += , @((New-Button "$($i + 1). $($files[$i].LastWriteTime.ToString('yyyy-MM-dd HH:mm'))" "news:restore:${i}:$token"))
        }
    }
    $pager = @(Get-BridgePagerButtons -Window $window -Prefix 'newsbackpage')
    if ($pager.Count -gt 0) { $rows += , $pager }
    $rows += , @((New-Button (T 'news.backToManage') 'news:refresh'))
    return @{ inline_keyboard = $rows }
}

function Get-NewsScreenLine { param([string]$Text, [int]$Length = 80)
    # One headline as a line of the screen. Cut by text element, as the
    # bulletin table cuts its cells: eight headlines of up to a thousand
    # characters each made the screen a wall.
    $elements = [Globalization.StringInfo]::new($Text)
    if ($elements.LengthInTextElements -le $Length) { return $Text }
    return $elements.SubstringByTextElements(0, $Length) + '…'
}

function Get-NewsTickerManagementBlocks {
    <#
        The management screen as a table, as the bulletin's is: number,
        headline, and - for the draft's owner - whether it is new against the
        air. The first forty in ticker order, not the last: on a ticker the
        order is what goes out, and the trim note says what was left off.
    #>
    param([string]$Header, [object[]]$Items, [object[]]$Live, [switch]$Mine)
    $blocks = @(@{ type = 'heading'; text = (T 'news.table.title'); size = 3 })
    $blocks += @{ type = 'paragraph'; text = (ConvertFrom-TelegramHtmlText $Header) }
    $all = @($Items)
    if ($all.Count -eq 0) { return $blocks }
    $shown = @($all | Select-Object -First 40)
    $cells = @(, @( @{ text = '#'; is_header = $true }, @{ text = (T 'news.table.headline'); is_header = $true } ))
    if ($Mine) { $cells[0] += @{ text = (T 'news.table.state'); is_header = $true } }
    for ($i = 0; $i -lt $shown.Count; $i++) {
        $row = @( @{ text = [string]($i + 1) }, @{ text = (Get-NewsScreenLine -Text ([string]$shown[$i]) -Length 60) } )
        if ($Mine) { $row += @{ text = $(if (@($Live) -contains [string]$shown[$i]) { (T 'news.table.onAir') } else { '🆕' }) } }
        $cells += , $row
    }
    $blocks += @{ type = 'table'; cells = $cells; is_striped = $true; is_compact = $true; is_bordered = $true }
    if ($all.Count -gt $shown.Count) { $blocks += @{ type = 'paragraph'; text = (T 'news.table.firstOnly' $shown.Count ($all.Count - $shown.Count)) } }
    return $blocks
}

function Show-NewsTickerManagementScreen { param([long]$ChatId,[long]$UserId,[int]$MessageId=0)
    <#
        Whoever holds the draft sees the draft - what they are about to
        publish - with what is new against the air marked, and how many live
        headlines publishing would drop. Everyone else sees the live ticker.
        It used to show the live ticker to the draft's owner too, with the
        draft as one line and a count.

        Redrawn in place when a message is given, as the boards screens are;
        a new message per tap left a column of stale screens whose buttons
        still looked live.
    #>
    $snapshot=Get-NewsTickerConfiguredSnapshot
    $mine = Get-NewsTickerDraft -UserId $UserId
    $text=if(-not $snapshot.Success){(T 'news.fileUnreadable' $($snapshot.Error))}
    else {
        $live = @($snapshot.Items)
        $header = (T 'news.manage' $(Get-ArabicCountNoun -Count $live.Count -One 'خبر' -Two 'خبران' -Few 'أخبار' -Many 'خبرًا' -EnglishOne 'headline' -EnglishMany 'headlines'))
        $items = if ($mine) { @($mine.Items) } else { $live }
        $body = ''
        if ($mine) {
            $diff = Get-NewsDraftDiff -Draft $items -Live $live
            $header += (T 'news.draftHeading' @($items).Count @($diff.Added).Count)
            if (@($diff.Removed).Count -gt 0) { $header += "`n" + (T 'news.draftRemoves' @($diff.Removed).Count) }
        }
        if (@($items).Count -gt 0) {
            $n = 0
            $body = (@($items | Select-Object -First 8) | ForEach-Object {
                    $n++
                    $mark = if ($mine -and $live -notcontains [string]$_) { '🆕 ' } else { '' }
                    "$n. $mark$(Get-NewsScreenLine -Text ([string]$_))"
                }) -join "`n"
            $rest = @($items).Count - 8
            $tail = if ($rest -gt 0) { (T 'news.andMore' $(Get-ArabicCountNoun -Count $rest -One 'خبر' -Two 'خبران' -Few 'أخبار' -Many 'خبرًا' -EnglishOne 'headline' -EnglishMany 'headlines')) } else { '' }
            "$header`n`n$body$tail"
        } else { (T 'news.tickerEmpty' $header) }
    }
    $beforeDraftLines = $text
    if (Test-NewsTickerDraftOpen -Draft $script:NewsTickerDraft) {
        $by = [long](Get-JsonProp $script:NewsTickerDraft 'HandedOverBy')
        $byText = if ($by -gt 0) { (T 'news.handedOverBy' $(Get-UserDisplayName -UserId $by)) } else { '' }
        $text += (T 'news.openDraftLine' $byText $(@($script:NewsTickerDraft.Items).Count))
    }
    elseif($script:NewsTickerDraft -and -not $mine){$text+=(T 'news.lockedDraftLine' $(Get-UserDisplayName -UserId ([long]$script:NewsTickerDraft.OwnerUserId)) $(@($script:NewsTickerDraft.Items).Count))}
    $pending = $script:NewsLockRequest
    if ($mine -and $pending -and (Test-NewsLockRequestDraft -Request $pending -Draft $mine)) {
        $requesterName = Get-UserDisplayName -UserId ([long](Get-JsonProp $pending 'RequesterUserId'))
        $text += "`n" + (T 'news.lockReplyPending' $requesterName)
    }
    $keyboard = Get-NewsTickerManagementKeyboard -ChatId $ChatId -UserId $UserId
    # The pressed message is redrawn by whichever version lands - the table,
    # or its text - through the one refresh mark every screen uses.
    if ($MessageId -gt 0) { $script:RefreshTarget = @{ ChatId = $ChatId; MessageId = $MessageId } }
    if ($snapshot.Success) {
        $tableItems = if ($mine) { @($mine.Items) } else { @($snapshot.Items) }
        $blocks = Get-NewsTickerManagementBlocks -Header ("$header$($text.Substring($beforeDraftLines.Length))") -Items $tableItems -Live @($snapshot.Items) -Mine:([bool]$mine)
        if (Send-TelegramRichMessage -ChatId $ChatId -Blocks $blocks -ReplyMarkup $keyboard) { return }
    }
    Send-TelegramMessage -ChatId $ChatId -Text $text -ReplyMarkup $keyboard
}

function Get-NewsPasteParse { param([string]$Text)
    ConvertFrom-NewsPasteText -Text $Text -Separator ([string](Get-Setting 'NewsItemSeparator')) -MaxItemLength (Get-SettingInt 'NewsMaxItemLength' 1)
}

function Add-NewsTickerDraftItems {
    <#
        Several headlines into the draft as one block, in the order pasted.

        One at a time through Add-NewsTickerDraftItem would reverse them when
        new items go to the top: the last one pasted would lead. The block
        goes to the top or the end whole, as NewNewsItemAtTop says.

        Items already in the draft are skipped, and the block is cut at
        NewsMaxItems rather than refused whole - the review already told the
        operator how many would fit. Returns how many went in.
    #>
    param([long]$UserId, [string[]]$Items)
    $draft = Get-NewsTickerDraft -UserId $UserId; if (-not $draft) { return 0 }
    $existing = [Collections.Generic.HashSet[string]]::new([string[]]@($draft.Items), [StringComparer]::Ordinal)
    $room = [math]::Max(0, (Get-SettingInt 'NewsMaxItems' 1) - @($draft.Items).Count)
    $block = @(@($Items) | Where-Object { $existing.Add([string]$_) } | Select-Object -First $room)
    if ($block.Count -eq 0) { return 0 }
    $combined = if (Get-Setting 'NewNewsItemAtTop') { @($block) + @($draft.Items) } else { @($draft.Items) + @($block) }
    if (-not (Set-NewsTickerDraftItems -Draft $draft -Items $combined)) { return 0 }
    return $block.Count
}

function Get-NewsPastePlan {
    <# What the review shows and what confirming would do, from one place so
       the two cannot disagree. #>
    param([long]$UserId, [string[]]$Items)
    $draft = Get-NewsTickerDraft -UserId $UserId
    $inDraft = [Collections.Generic.HashSet[string]]::new([string[]]@(if ($draft) { $draft.Items }), [StringComparer]::Ordinal)
    $new = @(@($Items) | Where-Object { -not $inDraft.Contains([string]$_) })
    $draftCount = if ($draft) { @($draft.Items).Count } else { 0 }
    $room = [math]::Max(0, (Get-SettingInt 'NewsMaxItems' 1) - $draftCount)
    return [pscustomobject]@{
        New = @($new | Select-Object -First $room)
        AlreadyInDraft = @($Items).Count - $new.Count
        NoRoom = [math]::Max(0, $new.Count - $room)
    }
}

function Get-NewsPasteSnippet { param([string]$Text, [int]$Length = 50)
    # Escaped here, because this is the operator's pasted text going into an
    # HTML message, and cut by text element so an emoji is never halved.
    $elements = [Globalization.StringInfo]::new($Text)
    $cut = if ($elements.LengthInTextElements -gt $Length) { $elements.SubstringByTextElements(0, $Length) + '…' } else { $Text }
    return (ConvertTo-TelegramHtmlText -Text $cut)
}

function Show-NewsPasteReview {
    <#
        The review a multi-line paste gets before anything is added.

        Nothing goes into the draft from here: a paste is the one place a
        slip of the thumb can put thirty lines of somebody's chat into the
        ticker, so the count, the skips and the first few headlines are shown
        first. Redrawn in place as more of the paste arrives.
    #>
    param([long]$ChatId, [long]$UserId)
    $state = Get-PendingState -ChatId $ChatId
    if (-not $state -or $state.Mode -ne 'news_paste_review') { return }
    $items = @($state.Items)
    $plan = Get-NewsPastePlan -UserId $UserId -Items $items
    $lines = [Collections.Generic.List[string]]::new()
    $lines.Add((T 'news.paste.found' ($items.Count + @($state.TooLong).Count)))
    $lines.Add((T 'news.paste.new' @($plan.New).Count))
    if ($plan.AlreadyInDraft -gt 0) { $lines.Add((T 'news.paste.inDraft' $plan.AlreadyInDraft)) }
    if ([int]$state.Duplicates -gt 0) { $lines.Add((T 'news.paste.repeated' $([int]$state.Duplicates))) }
    if (@($state.TooLong).Count -gt 0) {
        $lines.Add((T 'news.paste.tooLong' @($state.TooLong).Count (Get-SettingInt 'NewsMaxItemLength' 1)))
        foreach ($long in @($state.TooLong | Select-Object -First 3)) { $lines.Add("   «$(Get-NewsPasteSnippet -Text $long -Length 40)»") }
    }
    if ($plan.NoRoom -gt 0) { $lines.Add((T 'news.paste.noRoom' $plan.NoRoom (Get-SettingInt 'NewsMaxItems' 1))) }
    if (@($plan.New).Count -gt 0) {
        $lines.Add('')
        $position = 0
        foreach ($item in @($plan.New | Select-Object -First 5)) { $position++; $lines.Add("$position. $(Get-NewsPasteSnippet -Text $item)") }
        if (@($plan.New).Count -gt 5) { $lines.Add((T 'news.paste.more' (@($plan.New).Count - 5))) }
    }
    $lines.Add('')
    $lines.Add((T 'news.paste.keepSending'))
    $rows = @()
    if (@($plan.New).Count -gt 0) {
        $where = if (Get-Setting 'NewNewsItemAtTop') { (T 'news.atStart') } else { (T 'news.atEnd') }
        $rows += , @( @{ text = (T 'news.paste.confirm' @($plan.New).Count $where); callback_data = 'news:pasteok'; style = 'success' } )
    }
    $rows += , @( @{ text = (T 'reply.cancelWord'); callback_data = 'news:pastecancel' } )
    $markup = @{ inline_keyboard = $rows }
    $text = $lines -join "`n"
    $messageId = [int]$state.MessageId
    if ($messageId -gt 0 -and (Edit-TelegramMessageText -ChatId $ChatId -MessageId $messageId -Text $text -ReplyMarkup $markup -ParseMode HTML)) { return }
    Send-TelegramMessage -ChatId $ChatId -Text $text -ParseMode HTML -ReplyMarkup $markup | Out-Null
    $state.MessageId = [int]$script:LastTelegramMessageId
}

function Add-NewsPasteChunk {
    <#
        More of a paste arriving while its review is open.

        Telegram splits a message past 4096 characters into several, so a
        long paste lands as two or three messages a moment apart. Each joins
        the open batch instead of starting another, and the review redraws.
    #>
    param([long]$ChatId, [long]$UserId, [string]$Value)
    $state = Get-PendingState -ChatId $ChatId
    if (-not $state -or $state.Mode -ne 'news_paste_review' -or [long]$state.UserId -ne $UserId) { return }
    $parsed = Get-NewsPasteParse -Text $Value
    $seen = [Collections.Generic.HashSet[string]]::new([string[]]@($state.Items), [StringComparer]::Ordinal)
    $items = [Collections.Generic.List[string]]::new([string[]]@($state.Items))
    $duplicates = [int]$state.Duplicates + [int]$parsed.DuplicateCount
    foreach ($item in @($parsed.Items)) { if ($seen.Add([string]$item)) { $items.Add([string]$item) } else { $duplicates++ } }
    $state.Items = @($items)
    $state.TooLong = @(@($state.TooLong) + @($parsed.TooLong))
    $state.Duplicates = $duplicates
    Show-NewsPasteReview -ChatId $ChatId -UserId $UserId
}

function Complete-NewsPaste {
    <# The review's two buttons. The draft is re-read here, not trusted from
       the review: it may have been published or handed on since. #>
    param([long]$ChatId, [long]$UserId, [switch]$Cancel)
    $state = Get-PendingState -ChatId $ChatId
    $mine = $state -and $state.Mode -eq 'news_paste_review' -and [long]$state.UserId -eq $UserId
    if ($mine) { Clear-PendingState -ChatId $ChatId }
    $text = if ($Cancel) { (T 'news.paste.cancelled') }
    elseif (-not $mine) { (T 'news.paste.gone') }
    elseif (-not (Get-NewsTickerDraft -UserId $UserId)) { (T 'reply.noDraftOfYours') }
    else {
        $added = Add-NewsTickerDraftItems -UserId $UserId -Items @($state.Items)
        $where = if (Get-Setting 'NewNewsItemAtTop') { (T 'news.atStart') } else { (T 'news.atEnd') }
        if ($added -gt 0) { Write-BridgeLog "User $UserId pasted $added headline(s) into the news draft" }
        if ($added -gt 0) { (T 'news.paste.added' $added $where) } else { (T 'news.paste.nothingAdded') }
    }
    Send-TelegramMessage -ChatId $ChatId -Text $text -ReplyMarkup (Get-NewsTickerManagementKeyboard -ChatId $ChatId -UserId $UserId)
}

function Complete-NewsTickerAddText { param([long]$ChatId,[long]$UserId,[string]$Value)
    Clear-PendingState -ChatId $ChatId
    # One headline goes straight in, as it always has. Anything more - several
    # lines, a repeat, a line too long - opens the review instead of failing
    # with "check the text and the limits", which is what a paste used to get.
    $paste = Get-NewsPasteParse -Text $Value
    if (@($paste.Items).Count -ne 1 -or @($paste.TooLong).Count -gt 0 -or [int]$paste.DuplicateCount -gt 0) {
        if (@($paste.Items).Count + @($paste.TooLong).Count -eq 0) {
            Send-TelegramMessage -ChatId $ChatId -Text (T 'news.addFailed') -ReplyMarkup (Get-NewsTickerManagementKeyboard -ChatId $ChatId -UserId $UserId)
            return
        }
        Set-PendingState -ChatId $ChatId -State @{
            Mode = 'news_paste_review'; UserId = $UserId; StartedAt = (Get-Date)
            Items = @($paste.Items); TooLong = @($paste.TooLong); Duplicates = [int]$paste.DuplicateCount; MessageId = 0
        } | Out-Null
        Show-NewsPasteReview -ChatId $ChatId -UserId $UserId
        return
    }
    $ok=Add-NewsTickerDraftItem -UserId $UserId -Text ([string]@($paste.Items)[0])
    # Says where it landed, so "first" is visible rather than assumed.
    $where = if (Get-Setting 'NewNewsItemAtTop') { (T 'news.atStart') } else { (T 'news.atEnd') }
    Send-TelegramMessage -ChatId $ChatId -Text $(if($ok){(T 'news.added' $where)}else{(T 'news.addFailed')}) -ReplyMarkup (Get-NewsTickerManagementKeyboard -ChatId $ChatId -UserId $UserId)
}

function Complete-NewsTickerEditText { param([long]$ChatId,[long]$UserId,[string]$Value)
    $state=Get-PendingState -ChatId $ChatId;if(-not $state -or $state.Mode-ne'news_edit_text'){return};$index=[int]$state.Index;Clear-PendingState -ChatId $ChatId
    if (-not (Test-NewsTickerConfirmation -UserId $UserId -Token ([string](Get-JsonProp $state 'Revision')))) {
        Send-TelegramMessage -ChatId $ChatId -Text (T 'news.draftChanged')
        return
    }
    $ok=Update-NewsTickerDraftItem -UserId $UserId -Index $index -Text $Value
    Send-TelegramMessage -ChatId $chatId -Text $(if($ok){(T 'news.itemUpdated')}else{(T 'news.editFailed')});Show-NewsTickerReorderScreen -ChatId $chatId -UserId $UserId
}

function Receive-NewsTickerImport { param($Document,[long]$ChatId,[long]$UserId)
    $state=Get-PendingState -ChatId $ChatId
    if(-not $state -or $state.Mode -ne 'news_import_upload' -or [long]$state.UserId -ne $UserId){Send-TelegramMessage -ChatId $ChatId -Text (T 'news.startImportFirst');return}
    $name=[string](Get-JsonProp $Document 'file_name');if([IO.Path]::GetExtension($name) -ine '.txt'){Send-TelegramMessage -ChatId $ChatId -Text (T 'news.txtOnly');return}
    $staged=Join-Path $script:newsImportDirectory ("news-$([guid]::NewGuid().ToString('N')).txt")
    try {
        Receive-TelegramDocument -FileId ([string](Get-JsonProp $Document 'file_id')) -DestinationPath $staged -MaximumBytes (Get-SettingInt 'NewsImportMaxBytes' 1)|Out-Null
        $snapshot=Get-NewsTickerSnapshot -Path $staged -Separator ([string](Get-Setting 'NewsItemSeparator')) -MaxItemLength (Get-SettingInt 'NewsMaxItemLength' 1) -MaxItems (Get-SettingInt 'NewsMaxItems' 1)
        if(-not $snapshot.Success){throw $snapshot.Error}
        $text=ConvertTo-NewsTickerText -Items @($snapshot.Items) -Separator ([string](Get-Setting 'NewsItemSeparator'))
        $result=Import-NewsTickerTextToDraft -UserId $UserId -Text $text -Mode replace
        if(-not $result.Success){throw $result.Error}
        Clear-PendingState -ChatId $ChatId
        Send-TelegramMessage -ChatId $ChatId -Text (T 'news.imported' $($result.Count)) -ReplyMarkup (Get-NewsTickerManagementKeyboard -ChatId $ChatId -UserId $UserId)
    } catch { Send-TelegramMessage -ChatId $ChatId -Text (T 'news.importFailed' $(Protect-SensitiveText $_.Exception.Message)) }
    finally {Remove-Item -LiteralPath $staged -Force -ErrorAction SilentlyContinue}
}
