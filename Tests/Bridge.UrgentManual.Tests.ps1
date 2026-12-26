#requires -Version 7
. (Join-Path $PSScriptRoot 'Bridge.TestContext.ps1')
Describe 'Full urgent reader and manual single story' {
    BeforeEach {
        $script:UrgentBoard = New-UrgentBoard
        $script:UrgentBoardRun = $null
        $script:PendingState.Clear()
        $script:OnAir = @{}
        $script:UrgentManualLive = @{}
        $script:UrgentWebNotice = $null
        $script:UrgentManualMode = @{}
        $script:ManualPayload = $null
        $script:ManualText = ('تفاصيل الخبر الطويل <نص> & ' * 8) + 'نهاية الخبر'
        $script:UrgentBoard = (Add-UrgentItem -Board $script:UrgentBoard -Text $script:ManualText -UserId 101).Value
        # Clean up any leftover manual state file from previous tests
        $leftover = Join-Path $TestDrive 'urgent-manual.json'
        if (Test-Path $leftover) { Remove-Item $leftover -Force -ErrorAction SilentlyContinue }
        Mock Get-UrgentTemplate { @{ Key='urgent'; Layer=7; Fields=@('Text','Kicker') } }
        Mock Get-UrgentSceneTiming { @{ LoopSeconds=8; IntroSeconds=2; OutroSeconds=2 } }
        Mock Send-TelegramMessage { $script:ManualPayload = @{Text=$Text; Markup=$ReplyMarkup} }
        Mock Edit-TelegramMessageText { $script:ManualPayload = @{Text=$Text; Markup=$ReplyMarkup}; $true }
        Mock Invoke-ShowTemplateResult { throw 'No air allowed in reader' }
        Mock Invoke-HideLayer { throw 'No air allowed in reader' }
        Mock Publish-WebChannelState {}
        Mock Get-WebUrgentLayerStatus {
            $scene = $script:OnAir[$Layer]
            @{ Success = $true; IsOnAir = $null -ne $scene; ActiveId = Get-JsonProp $scene 'ActiveId' }
        }
        Mock Get-TemplateNoticeAudience { @() }
    }
    It 'copies only a confirmed template-list urgent into the shared board and keeps it out of Play All' {
        $key = $script:MojazUrgentKey
        $script:UrgentBoard = New-UrgentBoard
        $script:TemplateUrgentFixture = @{ Key = $key; Layer = 7; Fields = @('Text', 'Kicker', 'Detail') }
        Mock Get-TemplateStore { @{ Map = @{ $script:MojazUrgentKey = $script:TemplateUrgentFixture } } }
        Mock Get-UrgentTemplate { $script:TemplateUrgentFixture }
        Mock Test-Authorized { $true }
        Mock Test-UrgentBoardAvailable { $true }
        Mock Get-TemplateAccessLevel { 'all' }
        Mock Get-TemplateNotifyScope { 'all' }
        Mock Get-WebTemplateFields {
            @{ name = 'Text'; required = $true; sensitive = $false; maxLength = 200 }
            @{ name = 'Kicker'; required = $false; sensitive = $false; maxLength = 200 }
            @{ name = 'Detail'; required = $false; sensitive = $false; maxLength = 200 }
        }
        Mock Invoke-ShowTemplateResult { @{ Success = $true; ActiveIdConfirmed = $false } }
        $request = @{ actor = 101L; key = $key; variables = @{ Text = 'خبر اليوم'; Kicker = 'عنوان ثانٍ'; Detail = 'تفاصيل' } }
        (Invoke-WebAirShow -Arguments $request).ok | Should -BeTrue
        @($script:UrgentBoard.Items).Count | Should -Be 0
        Get-UrgentWebNoticeId | Should -BeNullOrEmpty

        Mock Invoke-ShowTemplateResult {
            $script:OnAir[7] = @{ Key = $Key; At = Get-Date; ActiveId = 'fixture' }
            $script:LastWebTemplateText[$Key] = @{ Values = $Variables }
            @{ Success = $true; ActiveIdConfirmed = $true }
        }
        try {
            (Invoke-WebAirShow -Arguments $request).ok | Should -BeTrue
            @($script:UrgentBoard.Items).Count | Should -Be 1
            $row = $script:UrgentBoard.Items[0]
            $row.Enabled | Should -BeFalse
            (Get-UrgentItemVariables -Item $row).Detail | Should -Be 'تفاصيل'
            Get-UrgentCurrentItemId -ReadOnly | Should -BeExactly $row.Id
            (Invoke-WebUrgentManual -Arguments @{ actor = 102L; action = 'status' }).data.noticeHeadline | Should -Be 'خبر اليوم'
            (Invoke-WebUrgentManual -Arguments @{ actor = 101L; action = 'status' }).data.noticeHeadline | Should -BeNullOrEmpty
        }
        finally { $script:LastWebTemplateText.Remove($key) }
    }
    It 'reviews and corrects a standalone urgent, while a sequence retains control of its own layer (cache <Cache>)' -TestCases @(
        @{ Cache = $true }
        @{ Cache = $false }
    ) {
        param($Cache)
        $key = $script:MojazUrgentKey
        $script:LiveCorrectionFixture = @{ Key = $key; Layer = 7; Path = 'C:\test\urgent.cin'; PresetRevision = 'registry'
            Fields = @('Text', 'Secret'); FieldSensitive = @($false, $true) }
        Set-OnAirLayerRecord -Layer 7 -Record @{ Key = $key; Source = 'bridge'; At = Get-Date; ActiveId = 'fixture'; ScreenCopy = 'Text: قبل' }
        $script:LastSuccessfulLayerShows[7] = @{
            Key = $key; ActiveId = 'submitted-id'; EngineStartedAtTicks = 0L; TemplateRevision = 'registry'
            EventIdentityConfirmed = $false; DevicePath = 'gfx_7'; Variables = @{ Text = 'قبل'; Secret = 'private-snapshot' }
            WebTextIdentity = @{ ActiveId = 'fixture'; StartedAtTicks = 777L }
        }
        if ($Cache) { $script:LastWebTemplateText[$key] = @{ Values = @{ Text = 'قبل' }; Path = $script:LiveCorrectionFixture.Path; Layer = 7 } }
        else { $script:LastWebTemplateText.Remove($key) }
        Mock Get-TemplateStore { @{ Map = @{ $script:MojazUrgentKey = $script:LiveCorrectionFixture } } }
        Mock Test-Authorized { $true }
        Mock Test-MaintenanceControl { $true }
        Mock Test-TemplateAccess { @{ Allowed = $true } }
        Mock Test-PermanentGraphicAutoHideProtected { $false }
        Mock Resolve-AirGfxDevice { @{ StatusPath = 'gfx_7' } }
        Mock Get-TemplatePresetRegistryRevision { 'registry' }
        Mock Test-WebRollbackLocalScene { $true }
        Mock Get-WebAirTextField { @{ name = 'Text'; label = 'الخبر'; required = $true; maxLength = 200; type = 'Text' } }
        Mock Get-WebLayerStatus { @{ Success = $true } }
        Mock Get-CinegyLayerReviewStamp { 'active:fixture' }
        Mock Get-CinegyStatusStartTicks { 777L }
        Mock Test-ProgrammeBoardPostboxScope { $true }
        Mock Invoke-SetValues { $true }
        try {
            (Invoke-WebAirText -Arguments @{ actor = 101L; layer = 7; action = 'inspect' }).ok | Should -BeTrue
            $update = @{ actor = 101L; layer = 7; action = 'preview'; values = @{ Text = 'بعد التصحيح' } }
            $review = (Invoke-WebAirText -Arguments $update).data.plan.review
            $review | Should -Not -BeNullOrEmpty
            Should -Invoke Invoke-SetValues -Times 0 -Exactly
            $update.action = 'apply'
            $update.review = $review
            (Invoke-WebAirText -Arguments $update).ok | Should -BeTrue
            Should -Invoke Invoke-SetValues -Times 1 -Exactly -ParameterFilter { $Values.Text -eq 'بعد التصحيح' }
            if ($Cache) { $script:LastWebTemplateText[$key].Values.Text | Should -Be 'بعد التصحيح' }
            (Get-WebStatusSnapshot).layers[0].text | Should -BeExactly 'Text: بعد التصحيح'
            $saved = Get-Content -LiteralPath $script:onAirFile -Raw
            $saved | Should -Not -Match 'private-snapshot'
            ($saved | ConvertFrom-Json).Scenes[0].text | Should -BeExactly 'Text: بعد التصحيح'
            $update.action = 'preview'
            $update.review = $null
            $update.review = (Invoke-WebAirText -Arguments $update).data.plan.review
            $update.action = 'apply'
            Mock Get-CinegyLayerReviewStamp { 'active:replacement' }
            (Invoke-WebAirText -Arguments $update).error | Should -Be 'live_text_stale'
            Should -Invoke Invoke-SetValues -Times 1 -Exactly
            $script:UrgentBoardRun = @{ Layer = 7 }
            (Invoke-WebAirText -Arguments @{ actor = 101L; layer = 7; action = 'inspect' }).error | Should -Be 'live_text_managed'
        }
        finally {
            $script:UrgentBoardRun = $null
            $script:LastSuccessfulLayerShows.Remove(7)
            $script:LastWebTemplateText.Remove($key)
        }
    }
    It 'opens a paged full reader with navigation and no air commands' {
        $item = $script:UrgentBoard.Items[0]
        $item.Text = ('< & تفاصيل ' * 600)
        Show-UrgentReader -ChatId 100 -UserId 101 -ItemId $item.Id -MessageId 9
        $script:ManualPayload.Text.Length | Should -BeLessOrEqual 4096
        $script:ManualPayload.Text | Should -Match 'الخبر 1 من 1'
        $buttons = @($script:ManualPayload.Markup.inline_keyboard | ForEach-Object { $_ })
        @($buttons | Where-Object callback_data -like 'urgread:*').Count | Should -BeGreaterThan 0
        $chunks = @(Split-UrgentReaderText -Text $item.Text)
        ($chunks -join '') | Should -Be $item.Text
        Should -Invoke Invoke-ShowTemplateResult -Times 0 -Exactly
        Should -Invoke Invoke-HideLayer -Times 0 -Exactly
    }
    It 'shows only the chosen story after confirmation without starting a sequence' {
        Mock Test-Authorized { $true }
        Mock Test-MaintenanceControl { $true }
        Mock Invoke-ShowTemplateResult {
            $script:OnAir[7] = @{ Key='urgent'; At=[datetimeoffset]::Now; ActiveId='f691112c-e6a9-4397-9d00-703c977022f3' }
            @{ Success=$true; EventIdentityConfirmed=$true; UrgentEventReadConfirmed=$true; EventId='f691112c-e6a9-4397-9d00-703c977022f3'; AutoHideArmed=($AutoHideSeconds -gt 0) }
        }
        $id = $script:UrgentBoard.Items[0].Id
        Show-UrgentManualConfirm -ChatId 100 -UserId 101 -ItemId $id -MessageId 9
        Should -Invoke Invoke-ShowTemplateResult -Times 0 -Exactly
        $state = Get-PendingState -ChatId 100
        Invoke-UrgentManualAction -ChatId 100 -UserId 101 -Argument "show:$($state.Token)" | Should -BeTrue
        Should -Invoke Invoke-ShowTemplateResult -Times 1 -Exactly -ParameterFilter { $Variables.Text -eq $script:ManualText -and $AutoHideSeconds -eq 0 }
        $script:UrgentBoardRun | Should -BeNullOrEmpty
        Invoke-UrgentManualAction -ChatId 100 -UserId 101 -Argument "show:$($state.Token)" | Should -BeFalse
    }
    It 'offers a timed button beside run-on-air, and only the timed one carries the hide time' {
        Mock Test-Authorized { $true }
        Mock Test-MaintenanceControl { $true }
        Mock Invoke-ShowTemplateResult {
            $script:OnAir[7] = @{ Key='urgent'; At=[datetimeoffset]::Now; ActiveId='f691112c-e6a9-4397-9d00-703c977022f3' }
            @{ Success=$true; EventIdentityConfirmed=$true; UrgentEventReadConfirmed=$true; EventId='f691112c-e6a9-4397-9d00-703c977022f3'; AutoHideArmed=($AutoHideSeconds -gt 0) }
        }
        # The story holds the screen 90 s in a sequence, so the picker stars 90.
        $script:UrgentBoard.Items[0].IntervalSeconds = 90
        try {
            $id = $script:UrgentBoard.Items[0].Id
            $row = @((Get-UrgentItemKeyboard -Position 0).inline_keyboard[0])
            @($row | ForEach-Object { $_['callback_data'] }) | Should -Be @("urgsingle:$id", "urgsingle:${id}:t")

            # The timed button opens the template presets, starring the story's own gap.
            Show-UrgentTimedPicker -ChatId 100 -UserId 101 -ItemId $id -MessageId 9
            $picks = @($script:ManualPayload.Markup.inline_keyboard | ForEach-Object { $_ })
            @($picks | Where-Object { $_['callback_data'] -eq "urgt:${id}:90" -and $_['text'] -like '*⭐*' }).Count | Should -Be 1
            @($picks | Where-Object { $_['callback_data'] -eq "urgt:${id}:c" }).Count | Should -Be 1
            @($picks | Where-Object { $_['callback_data'] -eq "urgentb:item:$id" }).Count | Should -Be 1 -Because 'back returns to the story'

            # The plain button: no timer, as before.
            Show-UrgentManualConfirm -ChatId 100 -UserId 101 -ItemId $id -MessageId 9
            $script:ManualPayload.Text | Should -Not -Match ([regex]::Escape((Format-DurationSeconds -Seconds 90)))
            $state = Get-PendingState -ChatId 100
            Invoke-UrgentManualAction -ChatId 100 -UserId 101 -Argument "show:$($state.Token)" | Should -BeTrue
            Should -Invoke Invoke-ShowTemplateResult -Times 1 -Exactly -ParameterFilter { $AutoHideSeconds -eq 0 }

            # The timed button: the board's duration, said on the review and on the live message.
            $script:OnAir = @{}; $script:UrgentManualLive = @{}
            Invoke-UrgentTimedPick -ChatId 100 -UserId 101 -Argument "${id}:90" -MessageId 9 | Should -BeTrue
            $script:ManualPayload.Text | Should -Match ([regex]::Escape((Format-DurationSeconds -Seconds 90)))
            $state = Get-PendingState -ChatId 100
            Invoke-UrgentManualAction -ChatId 100 -UserId 101 -Argument "show:$($state.Token)" | Should -BeTrue
            Should -Invoke Invoke-ShowTemplateResult -Times 1 -Exactly -ParameterFilter { $AutoHideSeconds -eq 90 }
            $script:ManualPayload.Text | Should -Match ([regex]::Escape((Format-DurationSeconds -Seconds 90)))
        }
        finally { $script:UrgentBoard.Items[0].IntervalSeconds = 0 }
    }
    It 'takes a typed duration for the timed show, and asks again for a bad one' {
        Mock Test-Authorized { $true }
        $id = $script:UrgentBoard.Items[0].Id
        Invoke-UrgentTimedPick -ChatId 100 -UserId 101 -Argument "${id}:c" | Should -BeTrue
        (Get-PendingState -ChatId 100).Mode | Should -Be 'urgent_timed_custom'
        Complete-UrgentBoardText -ChatId 100 -UserId 101 -Value 'abc' | Should -BeFalse
        (Get-PendingState -ChatId 100).Mode | Should -Be 'urgent_timed_custom' -Because 'a wrong number keeps the flow open'
        Complete-UrgentBoardText -ChatId 100 -UserId 101 -Value '45' | Should -BeTrue
        (Get-PendingState -ChatId 100).Mode | Should -Be 'urgent_manual_confirm'
        (Get-PendingState -ChatId 100).AutoHideSeconds | Should -Be 45
        $script:ManualPayload.Text | Should -Match ([regex]::Escape((Format-DurationSeconds -Seconds 45)))
    }
    It 'keeps each user their own manual or sequence choice, across a restart' {
        Mock Test-Authorized { $true }
        Mock Confirm-TelegramCallback {}
        Mock Update-UserNameFromTelegram {}
        Mock Update-UserLastActivity {}
        Mock Show-UrgentBoardScreen {}
        Mock Write-BridgeLog {}
        $q = @{ id='m'; from=@{ id=101 }; message=@{ message_id=9; chat=@{ id=101; type='private' } }; data='urgmode:manual' }
        Invoke-CallbackQuery $q
        $buttons = @((Get-UrgentBoardKeyboard -ChatId 101 -UserId 101).inline_keyboard | ForEach-Object { $_ })
        @($buttons | Where-Object { $_['callback_data'] -eq 'urgmode:manual' -and $_['text'] -like '*✅*' }).Count | Should -Be 1 -Because 'user 101 chose manual'
        $other = @((Get-UrgentBoardKeyboard -ChatId 102 -UserId 102).inline_keyboard | ForEach-Object { $_ })
        @($other | Where-Object { $_['callback_data'] -eq 'urgmode:auto' -and $_['text'] -like '*✅*' }).Count | Should -Be 1 -Because 'user 102 still runs the sequence'
        Should -Invoke Write-BridgeLog -Times 1 -ParameterFilter { $Message -like 'User 101 set the urgent board to manual mode*saved: True*' }

        $script:UrgentManualMode = @{}
        Import-UrgentManualState
        $script:UrgentManualMode[[long]101] | Should -BeTrue -Because 'the choice survives a restart'
    }
    It 'withdraws the stop button when the story shown alone leaves air by any road' {
        Mock Test-Authorized { $true }
        Mock Test-MaintenanceControl { $true }
        Mock Invoke-ShowTemplateResult {
            $script:OnAir[7] = @{ Key='Urgent'; At=[datetimeoffset]::Now; ActiveId='f691112c-e6a9-4397-9d00-703c977022f3' }
            @{ Success=$true; EventIdentityConfirmed=$true; UrgentEventReadConfirmed=$true; EventId='f691112c-e6a9-4397-9d00-703c977022f3'; AutoHideArmed=($AutoHideSeconds -gt 0) }
        }
        Mock Write-BridgeLog { }
        $id = $script:UrgentBoard.Items[0].Id
        Show-UrgentManualConfirm -ChatId 100 -UserId 101 -ItemId $id -MessageId 9
        Invoke-UrgentManualAction -ChatId 100 -UserId 101 -Argument "show:$((Get-PendingState -ChatId 100).Token)" | Should -BeTrue
        Test-UrgentItemOnAir -Item $script:UrgentBoard.Items[0] | Should -BeTrue

        # The timer, another operator or the engine takes the layer: the
        # record goes through the one door, and the story is off air with it.
        Remove-OnAirLayerScenes -Layer 7

        Test-UrgentItemOnAir -Item $script:UrgentBoard.Items[0] | Should -BeFalse -Because 'a stop button for a story that is gone can only refuse'
        $script:UrgentManualLive.Count | Should -Be 0
        $row = @((Get-UrgentItemKeyboard -Position 0).inline_keyboard[0])
        @($row | ForEach-Object { $_['callback_data'] })[0] | Should -Be "urgsingle:$id"
    }

    It 'keeps the live stamp stable across the ways a record is written and read back' {
        $shown = [datetime]::new(2026, 9, 26, 18, 15, 42, 123, [System.DateTimeKind]::Local)
        $script:OnAir[7] = @{ Key='Urgent'; At=$shown; ActiveId='{SAME}' }
        $before = Get-UrgentLiveStamp -Layer 7
        # As read back from onair.json after a restart: a string, no fraction.
        $script:OnAir[7] = @{ Key='Urgent'; At=$shown.ToString('MM/dd/yyyy HH:mm:ss'); ActiveId='{SAME}' }
        Get-UrgentLiveStamp -Layer 7 | Should -Be $before -Because 'the show time changes shape after a restart; the scene has not'
        $script:OnAir[7] = @{ Key='Urgent'; At=$shown.ToString('o'); ActiveId='{SAME}' }
        Get-UrgentLiveStamp -Layer 7 | Should -Be $before
        $script:OnAir[7].ActiveId = '{OTHER}'
        Get-UrgentLiveStamp -Layer 7 | Should -Not -Be $before
    }

    It 'shows a story alone over a live sequence even after the board has moved a line' {
        Mock Test-Authorized { $true }
        Mock Test-MaintenanceControl { $true }
        Mock Stop-UrgentBoardRun { $script:UrgentBoardRun = $null; $true }
        Mock Invoke-ShowTemplateResult {
            $script:OnAir[7] = @{ Key='Urgent'; At=[datetimeoffset]::Now; ActiveId='f691112c-e6a9-4397-9d00-703c977022f3' }
            @{ Success=$true; EventIdentityConfirmed=$true; UrgentEventReadConfirmed=$true; EventId='f691112c-e6a9-4397-9d00-703c977022f3'; AutoHideArmed=($AutoHideSeconds -gt 0) }
        }
        $script:OnAir[7] = @{ Key=[string](Get-UrgentTemplate).Key; At=(Get-Date); ActiveId='{LINE-1}' }
        $script:UrgentBoardRun = @{ Step = 0; Steps = @(@{ Id = 'u_other'; Text = 'x' }); ChatId = 100; UserId = 101 }
        $id = $script:UrgentBoard.Items[0].Id
        Show-UrgentManualConfirm -ChatId 100 -UserId 101 -ItemId $id -MessageId 9
        $token = (Get-PendingState -ChatId 100).Token
        # The board moves to its next line: a new item id on the layer.
        $script:OnAir[7].ActiveId = '{LINE-2}'

        Invoke-UrgentManualAction -ChatId 100 -UserId 101 -Argument "show:$token" | Should -BeTrue -Because 'the confirmation said the board would be stopped first; a moved line is not a changed scene'

        Should -Invoke Stop-UrgentBoardRun -Times 1 -Exactly
        Should -Invoke Invoke-ShowTemplateResult -Times 1 -Exactly
    }

    It 'does not believe a shown-alone record whose scene is no longer on the layer' {
        Mock Write-BridgeLog { }
        # As restored from disk after a restart: the story left air yesterday,
        # the record stayed, and the layer holds nothing now.
        $script:UrgentManualLive[[long]122238225] = @{ Mode='urgent_manual_live'; Token='083871dd6b70'; ItemId=$script:UrgentBoard.Items[0].Id
            StartedAt=(Get-Date).AddHours(-17); UserId=122238225; Layer=7
            LiveStamp='["Urgent","{7F56594D-B8FC-11F1-96C5-C85EA97266A8}","2026-09-25T19:16:44.6232242+03:00"]' }
        $script:OnAir = @{}

        Test-UrgentItemOnAir -Item $script:UrgentBoard.Items[0] | Should -BeFalse
        $script:UrgentManualLive.Count | Should -Be 0 -Because 'a record the layer contradicts is dropped, not shown'
        Should -Invoke Write-BridgeLog -Times 1 -ParameterFilter { $Message -like '*stale*shown alone*122238225*' }
    }

    It 'remembers each chat''s board message across a restart' {
        $script:UrgentHomeMessage.Clear()
        try {
            Set-UrgentHomeMessage -ChatId 100 -MessageId 55
            $script:UrgentHomeMessage.Clear()
            Import-UrgentManualState
            $script:UrgentHomeMessage[[long]100] | Should -Be 55
        }
        finally { $script:UrgentHomeMessage.Clear(); Save-UrgentManualState | Out-Null }
    }

    It 'pastes several lines as several stories, reviewed first, in order' {
        Mock Test-Authorized { $true }
        Mock Show-UrgentBoardScreen { $script:PasteNotice = $Notice; $script:PasteMessageId = $MessageId }
        Mock Add-AuditEntry { }
        Mock Write-BridgeValidatedJson { $true }
        # The review lands as message 77; the board must come back on it.
        Mock Send-TelegramMessage { $script:LastTelegramMessageId = 77 }
        $script:PasteNotice = ''; $script:PasteMessageId = 0
        $before = @($script:UrgentBoard.Items).Count
        Start-UrgentRowPaste -ChatId 100 -UserId 101
        (Get-PendingState -ChatId 100).Mode | Should -Be 'row_paste_review'
        Add-RowPasteChunk -ChatId 100 -UserId 101 -Value "الأول`n`n  الثاني  `nالثالث"
        @($script:UrgentBoard.Items).Count | Should -Be $before -Because 'nothing is added before the review is confirmed'
        @((Get-PendingState -ChatId 100).Rows).Count | Should -Be 3

        Complete-RowPaste -ChatId 100 -UserId 101

        @($script:UrgentBoard.Items | Select-Object -Last 3 | ForEach-Object { [string]$_.Text }) | Should -Be @('الأول', 'الثاني', 'الثالث')
        $script:PasteNotice | Should -Match '3'
        $script:PasteMessageId | Should -Be 77 -Because 'the board returns on the review message the operator is looking at'
        Get-PendingState -ChatId 100 | Should -BeNullOrEmpty

        # Cancelling a review returns to the board the same way.
        Start-UrgentRowPaste -ChatId 100 -UserId 101
        Add-RowPasteChunk -ChatId 100 -UserId 101 -Value 'خبر'
        $script:PasteMessageId = 0
        Complete-RowPaste -ChatId 100 -UserId 101 -Cancel
        $script:PasteMessageId | Should -Be 77
        $script:PasteNotice | Should -Be (T 'news.paste.cancelled')
    }

    It 'treats several lines typed into the single-story prompt as a paste' {
        Mock Show-RowPasteReview { }
        Set-PendingState -ChatId 100 -State @{ Mode = 'urgent_add_text'; UserId = 101; StartedAt = (Get-Date) } | Out-Null
        $before = @($script:UrgentBoard.Items).Count

        Complete-UrgentBoardText -ChatId 100 -UserId 101 -Value "خبر أ`nخبر ب" | Should -BeTrue

        @($script:UrgentBoard.Items).Count | Should -Be $before
        (Get-PendingState -ChatId 100).Mode | Should -Be 'row_paste_review'
        @((Get-PendingState -ChatId 100).Rows | ForEach-Object { $_.Text }) | Should -Be @('خبر أ', 'خبر ب')
        Clear-PendingState -ChatId 100
    }

    It 'reads a manual-mode file written before 8.71.3, keyed by private chat' {
        $legacy = '{"SchemaVersion":2,"SavedAt":"2026-09-21T10:31:39+03:00","States":[],"ManualMode":[{"ChatId":122238225,"Mode":true}],"Selections":[]}'
        Set-Content -LiteralPath (Get-UrgentManualFile) -Value $legacy -Encoding utf8
        Import-UrgentManualState
        $script:UrgentManualMode[[long]122238225] | Should -BeTrue
    }
    It 'offers manual mode and reaches full reading through actual callbacks' {
        Mock Test-Authorized { $true }
        Mock Confirm-TelegramCallback {}
        Mock Update-UserNameFromTelegram {}
        Mock Update-UserLastActivity {}
        Mock Show-UrgentBoardScreen {}
        $id=$script:UrgentBoard.Items[0].Id
        $q=@{id='manual';from=@{id=101};message=@{message_id=9;chat=@{id=100;type='private'}};data='urgmode:manual'}
        Invoke-CallbackQuery $q
        $buttons=@((Get-UrgentBoardKeyboard -ChatId 100 -UserId 101).inline_keyboard | ForEach-Object { $_ })
        $buttons.callback_data | Should -Not -Contain 'urgentb:review:all'
        $buttons.callback_data | Should -Contain "urgread:${id}:0"
        $q.data="urgread:${id}:0"
        Invoke-CallbackQuery $q
        $script:ManualPayload.Text | Should -Match 'نهاية الخبر'
        $q.data="urgsingle:$id"
        Invoke-CallbackQuery $q
        (Get-PendingState -ChatId 100).Mode | Should -Be 'urgent_manual_confirm'
        Should -Invoke Invoke-ShowTemplateResult -Times 0 -Exactly
    }
    It 'notifies authorized unmuted recipients only after the exact manual event is confirmed' {
        Mock Test-Authorized { $UserId -in 100, 101, 102, 103, 104 }
        Mock Test-MaintenanceControl { $true }
        Mock Test-TemplateAccess { @{ Allowed = $UserId -ne 104 } }
        Mock Test-AirNoticeMuted { $UserId -eq 103 }
        Mock Get-TemplateNotifyScope { 'all' }
        Mock Get-TemplateNoticeAudience {
            @(100, 102, 103, 104) | Where-Object { $_ -ne $ActorChatId }
        }
        Mock Send-AirCollisionWarning { 0 }
        $script:NoticeButtons = @{}
        Mock Send-AirNoticeOrHold {
            $script:NoticeButtons[[long]$ChatId] = $Markup.inline_keyboard[0][0].callback_data
            $true
        }
        $urgentEventId = 'f691112c-e6a9-4397-9d00-703c977022f3'
        $script:OnAir[7] = @{ Key = 'Urgent'; ActiveId = $urgentEventId; At = Get-Date; ScreenCopy = 'محتوى آمن' }
        $item = $script:UrgentBoard.Items[0].Id
        try {
            Set-UrgentManualLiveState -ChatId 100 -UserId 100 -ItemId $item -Layer 7 -Result @{ Success = $true } -AutoHideSeconds 15 | Should -BeNullOrEmpty
            Get-UrgentWebNoticeId | Should -BeNullOrEmpty
            Should -Invoke Send-AirNoticeOrHold -Times 0 -Exactly

            $shown = @{ Success = $true; EventIdentityConfirmed = $true; UrgentEventReadConfirmed = $true; EventId = $urgentEventId; AutoHideArmed = $true }
            Set-UrgentManualLiveState -ChatId 100 -UserId 100 -ItemId $item -Layer 7 -Result $shown -AutoHideSeconds 15 -FromWeb | Out-Null
            $notice = Get-UrgentWebNoticeId
            $notice | Should -Match '^[a-f0-9]{32}$'
            Get-UrgentWebNoticeForActor -Actor 102 | Should -BeExactly $notice
            Get-UrgentWebNoticeForActor -Actor 100 | Should -BeNullOrEmpty
            Get-UrgentWebNoticeForActor -Actor 103 | Should -BeNullOrEmpty
            Get-UrgentWebNoticeForActor -Actor 104 | Should -BeNullOrEmpty
            Set-UrgentManualLiveState -ChatId 100 -UserId 100 -ItemId $item -Layer 7 -Result $shown -AutoHideSeconds 15 -FromWeb | Out-Null
            Get-UrgentWebNoticeId | Should -BeExactly $notice
            Should -Invoke Send-AirNoticeOrHold -Times 2 -Exactly
            $script:NoticeButtons.Count | Should -Be 2
            $script:NoticeButtons[100L] | Should -Match '^urgmanual:hide:'
            $script:NoticeButtons[102L] | Should -Not -Be $script:NoticeButtons[100L]
            $peerToken = Get-CallbackArg $script:NoticeButtons[102L] 'urgmanual:hide:'
            (Invoke-UrgentManualHide -ChatId 100 -UserId 100 -Token $peerToken) | Should -Be 'urgent_stale'
            Should -Invoke Invoke-HideLayer -Times 0 -Exactly
            Mock Invoke-HideLayer { $script:OnAir.Remove(7); $true }
            (Invoke-UrgentManualHide -ChatId 102 -UserId 102 -Token $peerToken) | Should -Be 'hidden'
            Should -Invoke Invoke-HideLayer -Times 1 -Exactly -ParameterFilter { $ExpectedLayerStamp -eq "active:$urgentEventId" }
            Get-UrgentManualControl -ChatId 100 -UserId 100 | Should -BeNullOrEmpty
            Get-UrgentWebNoticeId | Should -BeExactly $notice -Because 'a short timed show still has a notice after leaving air'

            $script:NoticeButtons.Clear()
            $shown.EventId = '4bc680c0-044d-42a3-b6e7-201a81df24c2'
            $script:OnAir[7] = @{ Key = 'Urgent'; ActiveId = $shown.EventId; At = Get-Date }
            Set-UrgentManualLiveState -ChatId 100 -UserId 100 -ItemId $item -Layer 7 -Result $shown -AutoHideSeconds 15 | Out-Null
            $telegramOrigin = Get-UrgentWebNoticeId
            $telegramOrigin | Should -Not -Be $notice
            Get-UrgentWebNoticeForActor -Actor 100 | Should -BeExactly $telegramOrigin
            $script:NoticeButtons.ContainsKey(100L) | Should -BeFalse -Because 'the Telegram actor already sees the show confirmation there'
            $script:NoticeButtons.ContainsKey(102L) | Should -BeTrue
        }
        finally { Remove-Variable -Name NoticeButtons -Scope Script }
    }

    It 'requires the separate Cinegy reads to identify the same manual urgent event' {
        $urgentEventId = 'f691112c-e6a9-4397-9d00-703c977022f3'
        $script:UrgentActiveDetailId = '4bc680c0-044d-42a3-b6e7-201a81df24c2'
        Mock Get-TitlerLayerStatus {
            $detail = $script:UrgentActiveDetailId
            @{ Success = $true; IsOnAir = $true; ActiveId = 'f691112c-e6a9-4397-9d00-703c977022f3'
               ActiveXml = "<Item Id=`"$detail`" IsEmpty=`"n`" />" }
        }
        try {
            (Get-VerifiedCinegyShowIdentity -Key 'Urgent' -Layer 7 -ExpectedActiveId $urgentEventId -RequireEventIdentity -CaptureUrgentEvent).Success | Should -BeFalse
            $script:UrgentActiveDetailId = $urgentEventId
            $identity = Get-VerifiedCinegyShowIdentity -Key 'Urgent' -Layer 7 -ExpectedActiveId $urgentEventId -RequireEventIdentity -CaptureUrgentEvent
            $identity.ConsistentItem | Should -BeTrue
            Should -Invoke Get-TitlerLayerStatus -Times 2 -Exactly -ParameterFilter { $RequireConsistentIdentity }
        }
        finally { Remove-Variable -Name UrgentActiveDetailId -Scope Script }
    }

    It 'publishes a browser marker only for a sequence launch whose first event is confirmed' {
        Mock Test-UrgentBoardAvailable { $true }
        Mock Save-UrgentRunState { $true }
        Mock Get-UrgentPlanSummary { 'fixture sequence' }
        Mock Add-AuditEntry {}
        Mock Write-AuditRecord {}
        $plan = @{ Steps = @(@{ Text = 'first' }, @{ Text = 'second' }); TotalSeconds = 20 }
        $script:SequenceEventConfirmed = $false
        Mock Invoke-ShowTemplateResult {
            $fixtureEvent = '4bc680c0-044d-42a3-b6e7-201a81df24c2'
            $script:OnAir[7] = @{ Key = 'Urgent'; At = Get-Date; ActiveId = $fixtureEvent }
            @{ Success = $true; EventIdentityConfirmed = $true; UrgentEventReadConfirmed = $script:SequenceEventConfirmed; EventId = $fixtureEvent }
        }
        try {
            Start-UrgentBoardRun -ChatId 100 -UserId 101 -ReviewedPlan $plan -Quiet | Should -BeTrue
            Get-UrgentWebNoticeId | Should -BeNullOrEmpty
            $script:UrgentBoardRun = $null
            $script:SequenceEventConfirmed = $true
            Start-UrgentBoardRun -ChatId 100 -UserId 101 -ReviewedPlan $plan -Quiet | Should -BeTrue
            $notice = Get-UrgentWebNoticeId
            $notice | Should -Match '^[a-f0-9]{32}$'
            Start-UrgentBoardRun -ChatId 100 -UserId 101 -ReviewedPlan $plan -Quiet | Should -BeFalse
            Get-UrgentWebNoticeId | Should -BeExactly $notice
            Should -Invoke Publish-WebChannelState -Times 1 -Exactly
            $script:UrgentManualLive.Count | Should -Be 0
        }
        finally { Remove-Variable -Name SequenceEventConfirmed -Scope Script }
    }

    It 'does not hide a newer show even when template and ActiveId are reused' {
        Mock Test-Authorized { $true }
        Mock Test-MaintenanceControl { $true }
        Mock Invoke-ShowTemplateResult { $script:OnAir[7]=@{Key='urgent';ActiveId='f691112c-e6a9-4397-9d00-703c977022f3';At=[datetimeoffset]::Now}; @{Success=$true; EventIdentityConfirmed=$true; UrgentEventReadConfirmed=$true; EventId='f691112c-e6a9-4397-9d00-703c977022f3'; AutoHideArmed=($AutoHideSeconds -gt 0)} }
        Mock Invoke-HideLayer { $script:OnAir.Remove(7); $true }
        Show-UrgentManualConfirm -ChatId 100 -UserId 101 -ItemId $script:UrgentBoard.Items[0].Id
        $token=(Get-PendingState -ChatId 100).Token
        Invoke-UrgentManualAction -ChatId 100 -UserId 101 -Argument "show:$token" | Should -BeTrue
        $hide=$script:UrgentManualLive[100L].Token
        $script:OnAir[7].At=$script:OnAir[7].At.AddSeconds(1)
        Invoke-UrgentManualAction -ChatId 100 -UserId 101 -Argument "hide:$hide" | Should -BeFalse
        Should -Invoke Invoke-HideLayer -Times 0 -Exactly
    }
    It 'refuses changed editorial text and failed automatic-run stop before showing' {
        Mock Test-Authorized { $true }
        Mock Test-MaintenanceControl { $true }
        Mock Stop-UrgentBoardRun { $false }
        $id=$script:UrgentBoard.Items[0].Id
        Show-UrgentManualConfirm -ChatId 100 -UserId 101 -ItemId $id
        $token=(Get-PendingState -ChatId 100).Token
        $script:UrgentBoard.Items[0].Text='تعديل لاحق'
        Invoke-UrgentManualAction -ChatId 100 -UserId 101 -Argument "show:$token" | Should -BeFalse
        $script:UrgentBoardRun=@{Step=0}
        Show-UrgentManualConfirm -ChatId 100 -UserId 101 -ItemId $id
        $token=(Get-PendingState -ChatId 100).Token
        Invoke-UrgentManualAction -ChatId 100 -UserId 101 -Argument "show:$token" | Should -BeFalse
        Should -Invoke Stop-UrgentBoardRun -Times 1 -Exactly
        Should -Invoke Invoke-ShowTemplateResult -Times 0 -Exactly
    }
    It 'returns to reading on cancel and makes the old show confirmation unusable' {
        Mock Test-Authorized { $true }
        Mock Test-MaintenanceControl { $true }
        $id=$script:UrgentBoard.Items[0].Id
        Show-UrgentManualConfirm -ChatId 100 -UserId 101 -ItemId $id
        $token=(Get-PendingState -ChatId 100).Token
        Show-UrgentReader -ChatId 100 -UserId 101 -ItemId $id
        Invoke-UrgentManualAction -ChatId 100 -UserId 101 -Argument "show:$token" | Should -BeFalse
        Should -Invoke Invoke-ShowTemplateResult -Times 0 -Exactly
    }
    It 'shows story one hides it and then shows story four through real callbacks' {
        Mock Test-Authorized { $true }; Mock Test-MaintenanceControl { $true }
        Mock Confirm-TelegramCallback {}; Mock Update-UserNameFromTelegram {}; Mock Update-UserLastActivity {}
        Mock Invoke-HideLayer { $script:OnAir.Remove(7); $true }
        Mock Invoke-ShowTemplateResult { $script:OnAir[7]=@{Key='urgent';ActiveId='f691112c-e6a9-4397-9d00-703c977022f3';At=[datetimeoffset]::Now}; @{Success=$true; EventIdentityConfirmed=$true; UrgentEventReadConfirmed=$true; EventId='f691112c-e6a9-4397-9d00-703c977022f3'; AutoHideArmed=($AutoHideSeconds -gt 0)} }
        for($n=2;$n -le 4;$n++) { $script:UrgentBoard=(Add-UrgentItem -Board $script:UrgentBoard -Text "خبر $n" -UserId 101).Value }
        $q=@{id='manual-chain';from=@{id=101};message=@{message_id=9;chat=@{id=100;type='private'}};data="urgsingle:$($script:UrgentBoard.Items[0].Id)"}
        Invoke-CallbackQuery $q
        $q.data="urgmanual:show:$((Get-PendingState -ChatId 100).Token)"; Invoke-CallbackQuery $q
        $oldHide="urgmanual:hide:$($script:UrgentManualLive[100L].Token)"
        $q.data=$oldHide; Invoke-CallbackQuery $q
        $script:OnAir.ContainsKey(7) | Should -BeFalse
        $q.data="urgsingle:$($script:UrgentBoard.Items[3].Id)"; Invoke-CallbackQuery $q
        $q.data="urgmanual:show:$((Get-PendingState -ChatId 100).Token)"; Invoke-CallbackQuery $q
        $q.data=$oldHide; Invoke-CallbackQuery $q
        Should -Invoke Invoke-HideLayer -Times 1 -Exactly
        Should -Invoke Invoke-ShowTemplateResult -Times 2 -Exactly
        Should -Invoke Invoke-ShowTemplateResult -Times 1 -Exactly -ParameterFilter { $Variables.Text -eq 'خبر 4' }
        $script:UrgentBoardRun | Should -BeNullOrEmpty
    }
    It 'does not stop playback when manual show access or policy is denied' {
        Mock Test-Authorized { $true }; Mock Test-MaintenanceControl { $true }
        Mock Stop-UrgentBoardRun { $true }
        Mock Invoke-ShowTemplateResult { @{Success=$false} }
        $script:UrgentBoardRun=@{Step=0}
        Show-UrgentManualConfirm -ChatId 100 -UserId 101 -ItemId $script:UrgentBoard.Items[0].Id
        $token=(Get-PendingState -ChatId 100).Token
        Mock Test-TemplateAccess { @{Allowed=$false} }
        Invoke-UrgentManualAction -ChatId 100 -UserId 101 -Argument "show:$token" | Should -BeFalse
        Should -Invoke Stop-UrgentBoardRun -Times 0 -Exactly
        Should -Invoke Invoke-ShowTemplateResult -Times 0 -Exactly
        Mock Test-TemplateAccess { @{Allowed=$true} }
        Mock Test-TemplateShowPolicy { @{Allowed=$false} }
        Invoke-UrgentManualAction -ChatId 100 -UserId 101 -Argument "show:$token" | Should -BeFalse
        Should -Invoke Stop-UrgentBoardRun -Times 0 -Exactly
    }
    It 'rechecks revoked access before hiding a manually displayed story' {
        Mock Test-Authorized { $true }; Mock Test-MaintenanceControl { $true }
        Mock Invoke-ShowTemplateResult { $script:OnAir[7]=@{Key='urgent';ActiveId='f691112c-e6a9-4397-9d00-703c977022f3';At=[datetimeoffset]::Now}; @{Success=$true; EventIdentityConfirmed=$true; UrgentEventReadConfirmed=$true; EventId='f691112c-e6a9-4397-9d00-703c977022f3'; AutoHideArmed=($AutoHideSeconds -gt 0)} }
        Mock Invoke-HideLayer { $script:OnAir.Remove(7); $true }
        Show-UrgentManualConfirm -ChatId 100 -UserId 101 -ItemId $script:UrgentBoard.Items[0].Id
        Invoke-UrgentManualAction -ChatId 100 -UserId 101 -Argument "show:$((Get-PendingState -ChatId 100).Token)" | Should -BeTrue
        $button=@($script:ManualPayload.Markup.inline_keyboard | ForEach-Object { $_ } | Where-Object callback_data -like 'urgmanual:hide:*')[0].callback_data
        Mock Test-TemplateAccess { @{Allowed=$false} }
        Invoke-UrgentManualAction -ChatId 100 -UserId 101 -Argument (Get-CallbackArg $button 'urgmanual:') | Should -BeFalse
        Should -Invoke Invoke-HideLayer -Times 0 -Exactly
    }
    It 'stops a manually displayed story from the urgent board control' {
        Mock Test-Authorized { $true }; Mock Test-MaintenanceControl { $true }
        Mock Invoke-ShowTemplateResult { $script:OnAir[7]=@{Key='urgent';ActiveId='f691112c-e6a9-4397-9d00-703c977022f3';At=[datetimeoffset]::Now}; @{Success=$true; EventIdentityConfirmed=$true; UrgentEventReadConfirmed=$true; EventId='f691112c-e6a9-4397-9d00-703c977022f3'; AutoHideArmed=($AutoHideSeconds -gt 0)} }
        Mock Invoke-HideLayer { $script:OnAir.Remove(7); $true }
        $id = $script:UrgentBoard.Items[0].Id
        Show-UrgentManualConfirm -ChatId 100 -UserId 101 -ItemId $id
        Invoke-UrgentManualAction -ChatId 100 -UserId 101 -Argument "show:$((Get-PendingState -ChatId 100).Token)" | Should -BeTrue

        Stop-UrgentCurrentAir -ChatId 100 -UserId 101 | Should -BeTrue
        Should -Invoke Invoke-HideLayer -Times 1 -Exactly
        $script:UrgentManualLive.Count | Should -Be 0
    }
    It 'keeps the live hide button after canceled replacement and expired unrelated editing' {
        Mock Test-Authorized { $true }; Mock Test-MaintenanceControl { $true }
        Mock Invoke-ShowTemplateResult { $script:OnAir[7]=@{Key='urgent';ActiveId='f691112c-e6a9-4397-9d00-703c977022f3';At=[datetimeoffset]::Now}; @{Success=$true; EventIdentityConfirmed=$true; UrgentEventReadConfirmed=$true; EventId='f691112c-e6a9-4397-9d00-703c977022f3'; AutoHideArmed=($AutoHideSeconds -gt 0)} }
        Mock Invoke-HideLayer { $script:OnAir.Remove(7); $true }
        $id=$script:UrgentBoard.Items[0].Id
        Show-UrgentManualConfirm -ChatId 100 -UserId 101 -ItemId $id
        Invoke-UrgentManualAction -ChatId 100 -UserId 101 -Argument "show:$((Get-PendingState -ChatId 100).Token)" | Should -BeTrue
        $button=@($script:ManualPayload.Markup.inline_keyboard | ForEach-Object { $_ } | Where-Object callback_data -like 'urgmanual:hide:*')[0].callback_data
        Show-UrgentManualConfirm -ChatId 100 -UserId 101 -ItemId $id
        Show-UrgentReader -ChatId 100 -UserId 101 -ItemId $id
        Set-PendingState -ChatId 100 -State @{Mode='urgent_item_text';UserId=101;StartedAt=(Get-Date).AddDays(-1)}
        Invoke-UrgentManualAction -ChatId 100 -UserId 101 -Argument (Get-CallbackArg $button 'urgmanual:') | Should -BeTrue
        Should -Invoke Invoke-HideLayer -Times 1 -Exactly
    }
    It 'selections are saved to disk when Save-UrgentManualState runs' {
        $testFile = Join-Path $env:TEMP "urgent-manual-save-$(New-Guid).json"
        Mock Get-UrgentManualFile { $testFile }
        Set-UrgentSelectedIds -ChatId 100 -Ids @('u_sel0001', 'u_sel0002')
        Save-UrgentManualState | Out-Null
        (Get-Content $testFile -Raw | ConvertFrom-Json).Selections.Count | Should -Be 1
        if (Test-Path $testFile) { Remove-Item $testFile -Force -ErrorAction SilentlyContinue }
    }
    It 'persists manual show identity and mode across a restart' {
        $script:TestManualFile = Join-Path $env:TEMP "urgent-manual-persist-$(New-Guid).json"
        Mock Get-UrgentManualFile { $script:TestManualFile }
        Mock Test-Authorized { $true }; Mock Test-MaintenanceControl { $true }
        Mock Invoke-ShowTemplateResult { $script:OnAir[7]=@{Key='urgent';ActiveId='f691112c-e6a9-4397-9d00-703c977022f3';At=[datetimeoffset]::Now}; @{Success=$true; EventIdentityConfirmed=$true; UrgentEventReadConfirmed=$true; EventId='f691112c-e6a9-4397-9d00-703c977022f3'; AutoHideArmed=($AutoHideSeconds -gt 0)} }
        Mock Invoke-HideLayer { $script:OnAir.Remove(7); $true }
        $id=$script:UrgentBoard.Items[0].Id
        Show-UrgentManualConfirm -ChatId 100 -UserId 101 -ItemId $id
        Invoke-UrgentManualAction -ChatId 100 -UserId 101 -Argument "show:$((Get-PendingState -ChatId 100).Token)" | Should -BeTrue
        $savedLive = $script:UrgentManualLive[100L]
        $savedLive | Should -Not -BeNullOrEmpty
        $script:UrgentManualLive = @{}; $script:UrgentManualMode = @{}
        Import-UrgentManualState
        $script:UrgentManualLive[100L].Token | Should -Be $savedLive.Token
        if (Test-Path $script:TestManualFile) { Remove-Item $script:TestManualFile -Force -ErrorAction SilentlyContinue }
    }
    It 'clears the manual state file when all live shows end' {
        $testFile = Join-Path $env:TEMP "urgent-manual-clear-$(New-Guid).json"
        Mock Get-UrgentManualFile { $testFile }
        try {
            Mock Test-Authorized { $true }; Mock Test-MaintenanceControl { $true }
            Mock Invoke-ShowTemplateResult { $script:OnAir[7]=@{Key='urgent';ActiveId='f691112c-e6a9-4397-9d00-703c977022f3';At=[datetimeoffset]::Now}; @{Success=$true; EventIdentityConfirmed=$true; UrgentEventReadConfirmed=$true; EventId='f691112c-e6a9-4397-9d00-703c977022f3'; AutoHideArmed=($AutoHideSeconds -gt 0)} }
            Mock Invoke-HideLayer { $script:OnAir.Remove(7); $true }
            $id=$script:UrgentBoard.Items[0].Id
            Show-UrgentManualConfirm -ChatId 100 -UserId 101 -ItemId $id
            Invoke-UrgentManualAction -ChatId 100 -UserId 101 -Argument "show:$((Get-PendingState -ChatId 100).Token)" | Should -BeTrue
            $script:UrgentManualLive.Count | Should -BeGreaterThan 0
            $button=@($script:ManualPayload.Markup.inline_keyboard | ForEach-Object { $_ } | Where-Object callback_data -like 'urgmanual:hide:*')[0].callback_data
            Invoke-UrgentManualAction -ChatId 100 -UserId 101 -Argument (Get-CallbackArg $button 'urgmanual:') | Should -BeTrue
            $script:UrgentManualLive.Count | Should -Be 0
        } finally {
            if (Test-Path $testFile) { Remove-Item $testFile -Force -ErrorAction SilentlyContinue }
        }
    }
    It 'recovers safely from a corrupt manual state file' {
        $testFile = Join-Path $env:TEMP "urgent-manual-corrupt-$(New-Guid).json"
        Mock Get-UrgentManualFile { $testFile }
        Set-Content -Path $testFile -Value '{ invalid json [[}' -Encoding utf8
        { Import-UrgentManualState } | Should -Not -Throw
        $script:UrgentManualLive.Count | Should -Be 0
        $script:UrgentManualMode.Count | Should -Be 0
        if (Test-Path $testFile) { Remove-Item $testFile -Force -ErrorAction SilentlyContinue }
    }
    It 'ignores a manual record without state and continues restoring valid chats' {
        Mock Get-UrgentManualFile { Join-Path $TestDrive 'missing-manual-state.json' }
        Set-Content -LiteralPath (Get-UrgentManualFile) -Value '{"States":[{"ChatId":100},{"ChatId":200,"State":{"Token":"valid"}}]}'
        { Import-UrgentManualState } | Should -Not -Throw
        $script:UrgentManualLive.ContainsKey(100L) | Should -BeFalse
        $script:UrgentManualLive[200L].Token | Should -Be 'valid'
    }
    It 'restores manual controls from the validated backup after a torn primary' {
        Mock Get-UrgentManualFile { Join-Path $TestDrive 'backup-manual-state.json' }
        Set-Content -LiteralPath (Get-UrgentManualFile) -Value '{broken'
        Set-Content -LiteralPath "$(Get-UrgentManualFile).bak" -Value '{"States":[{"ChatId":200,"State":{"Token":"backup"}}]}'
        Import-UrgentManualState
        $script:UrgentManualLive.ContainsKey(200L) | Should -BeTrue
        $script:UrgentManualLive[200L].Token | Should -Be 'backup'
    }
    It 'restores manual controls when only their validated backup survives' {
        Mock Get-UrgentManualFile { Join-Path $TestDrive 'backup-only-manual-state.json' }
        Set-Content -LiteralPath "$(Get-UrgentManualFile).bak" -Value '{"States":[{"ChatId":200,"State":{"Token":"backup-only"}}]}'
        Import-UrgentManualState
        $script:UrgentManualLive.ContainsKey(200L) | Should -BeTrue
        Test-Path -LiteralPath (Get-UrgentManualFile) | Should -BeTrue
    }
    It 'removes the backup when manual state is intentionally cleared so startup cannot resurrect it' {
        Mock Get-UrgentManualFile { Join-Path $TestDrive 'cleared-manual-state.json' }
        $script:UrgentManualLive[200L] = @{ Token = 'old' }
        Save-UrgentManualState | Should -BeTrue
        Test-Path -LiteralPath "$(Get-UrgentManualFile).bak" | Should -BeTrue
        $script:UrgentManualLive.Clear()
        $script:UrgentManualMode.Clear()
        $script:UrgentSelections.Clear()
        $script:UrgentHomeMessage.Clear()
        Save-UrgentManualState | Should -BeTrue
        Test-Path -LiteralPath (Get-UrgentManualFile) | Should -BeFalse
        Test-Path -LiteralPath "$(Get-UrgentManualFile).bak" | Should -BeFalse
        Import-UrgentManualState
        $script:UrgentManualLive.Count | Should -Be 0
    }
    It 'reports a failed clear and retains the primary when the manual backup is locked' {
        Mock Get-UrgentManualFile { Join-Path $TestDrive 'locked-manual-backup.json' }
        $script:UrgentManualLive[200L] = @{ Token = 'old' }
        Save-UrgentManualState | Should -BeTrue
        $script:UrgentManualLive.Clear()
        $script:UrgentManualMode.Clear()
        $script:UrgentSelections.Clear()
        $script:UrgentHomeMessage.Clear()
        $manualBackupLock = [IO.File]::Open("$(Get-UrgentManualFile).bak", [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
        try {
            Save-UrgentManualState | Should -BeFalse
            Test-Path -LiteralPath (Get-UrgentManualFile) | Should -BeTrue
        }
        finally { $manualBackupLock.Dispose() }
    }
    It 'skips malformed numeric manual entries while restoring the valid entries' {
        Mock Get-UrgentManualFile { Join-Path $TestDrive 'malformed-manual-ids.json' }
        Set-Content -LiteralPath (Get-UrgentManualFile) -Value '{"States":[{"ChatId":"bad","State":{"Token":"bad"}},{"ChatId":200,"State":{"Token":"valid"}}],"ManualMode":[{"UserId":"bad","Mode":true},{"UserId":201,"Mode":true}],"HomeMessages":[{"ChatId":"bad","MessageId":5},{"ChatId":202,"MessageId":"bad"},{"ChatId":203,"MessageId":6}]}'
        { Import-UrgentManualState } | Should -Not -Throw
        $script:UrgentManualLive[200L].Token | Should -Be 'valid'
        $script:UrgentManualMode[201L] | Should -BeTrue
        $script:UrgentHomeMessage[203L] | Should -Be 6
        $script:UrgentHomeMessage.ContainsKey(202L) | Should -BeFalse
    }
    It 'shows T-12 fix buttons in the board keyboard when warnings apply' {
        Mock Test-Authorized { $true }
        Mock Test-UrgentSceneLoop { $false }
        Mock Get-UrgentRunCeiling { @{Seconds=30;AutoHideSeconds=30;Reason='autohide'} }
        $kb = Get-UrgentBoardKeyboard -ChatId 100
        $all = @($kb.inline_keyboard | ForEach-Object { $_ } | ForEach-Object { $_.callback_data })
        $all | Should -Contain 'urgentb:timing'
    }
    It 'keeps the complete long story in field mapping and the bot detail screen' {
        $item = @($script:UrgentBoard.Items)[0]
        (Get-UrgentItemVariables -Item $item).Text | Should -Be $script:ManualText
        Show-UrgentItemScreen -ChatId 100 -Position 0 -MessageId 9
        $script:ManualPayload.Text | Should -Match ([regex]::Escape((ConvertTo-TelegramHtmlText $script:ManualText)))
        $script:ManualPayload.Text | Should -Match 'نهاية الخبر'
        Should -Invoke Invoke-ShowTemplateResult -Times 0 -Exactly
    }
}
