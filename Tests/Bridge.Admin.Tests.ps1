#requires -Version 7
<#
    Bridge.Admin.Tests.ps1 - Administrator tools, diagnostics, audit, and reports.

    Split out of Bridge.Tests.ps1; the shared setup lives in
    Bridge.TestContext.ps1.
#>

. (Join-Path $PSScriptRoot 'Bridge.TestContext.ps1')

Describe 'Per-user operation history and safe retry' {
    BeforeEach {
        $script:UserOperationHistory = @{}
        $script:LastShowAttempts = @{}
        $script:auditFile = Join-Path $TestDrive 'audit.jsonl'
        Mock Write-BridgeLog { }
        Mock Send-TelegramMessage { }
    }

    It 'keeps operation history isolated by Telegram user id without editorial values' {
        Write-AirOperationResult -OperationId one -Action SHOW -Result failed -DurationMs 10 -UserId 101 -ChatId 101 -Layer 4 -Target urgent -ErrorText timeout
        Write-AirOperationResult -OperationId two -Action HIDE -Result success -DurationMs 5 -UserId 202 -ChatId 202 -Layer 7 -Target ticker

        $first = @(Get-UserOperationHistory -UserId 101)
        $second = @(Get-UserOperationHistory -UserId 202)
        $first.Count | Should -Be 1
        $first[0].OperationId | Should -Be 'one'
        $first[0].Target | Should -Be 'urgent'
        $first[0].PSObject.Properties.Name | Should -Not -Contain 'Variables'
        $second.Count | Should -Be 1
        $second[0].OperationId | Should -Be 'two'
    }

    It 'reopens review for the same users last SHOW attempt instead of sending directly' {
        $script:LastShowAttempts['101'] = @{ Key = 'urgent'; Variables = @{ Headline = 'review me' }; AutoHideSeconds = 20 }
        Mock Get-TemplateIndex { 3 }
        Mock Start-ShowFlow { }
        Mock Show-TitlerTemplate { throw 'must not send during retry request' }

        Invoke-RetryLastShowAttempt -ChatId 101 -UserId 101

        Should -Invoke Start-ShowFlow -Times 1 -Exactly -ParameterFilter {
            $TemplateIndex -eq 3 -and $ChatId -eq 101 -and $UserId -eq 101 -and
                $InitialValues.Headline -eq 'review me' -and $ReviewImmediately
        }
        Should -Invoke Show-TitlerTemplate -Times 0 -Exactly
    }

    It 'shows only the requesting users recent operations with a retry button' {
        Add-UserOperationHistory -OperationId one -Action SHOW -Result failed -DurationMs 10 -UserId 101 -Layer 4 -Target urgent
        Add-UserOperationHistory -OperationId two -Action SHOW -Result success -DurationMs 10 -UserId 202 -Layer 7 -Target private
        $script:LastShowAttempts['101'] = @{ Key = 'urgent'; Variables = @{}; AutoHideSeconds = 0 }

        Invoke-MyOperationsCommand -ChatId 101 -UserId 101

        Should -Invoke Send-TelegramMessage -Times 1 -Exactly -ParameterFilter {
            $Text -match 'urgent' -and $Text -notmatch 'private' -and
                @($ReplyMarkup.inline_keyboard | ForEach-Object { $_ } | ForEach-Object { $_.text }) -contains '🔁 إعادة محاولة آمنة'
        }
    }

    It 'speaks Arabic to the operator instead of leaking the wire verbs' {
        Add-UserOperationHistory -OperationId one -Action SHOW -Result success -DurationMs 120 -UserId 101 -Layer 4 -Target urgent
        Add-UserOperationHistory -OperationId two -Action HIDE -Result failed -DurationMs 90 -UserId 101 -Layer 7 -Target lower

        Invoke-MyOperationsCommand -ChatId 101 -UserId 101

        Should -Invoke Send-TelegramMessage -Times 1 -Exactly -ParameterFilter {
            # Arabic wording, not SHOW/HIDE, and no millisecond counter.
            $Text -match 'عرض «urgent» على الطبقة 4' -and
                $Text -match 'فشل إخفاء «lower» على الطبقة 7' -and
                $Text -notmatch 'SHOW' -and $Text -notmatch 'HIDE' -and $Text -notmatch 'ms' -and
                $Text -match 'افحص الاتصال ثم أعد المحاولة'
        }
    }

    It 'shows the text that actually reached the screen' {
        # The template key alone does not tell an operator which of five
        # breaking-news straps they ran; the copy does.
        Add-UserOperationHistory -OperationId one -Action SHOW -Result success -DurationMs 10 `
            -UserId 101 -Layer 6 -Target 'breaking-news' -Values 'Headline.Text: انطلاق القمة'

        Invoke-MyOperationsCommand -ChatId 101 -UserId 101

        Should -Invoke Send-TelegramMessage -Times 1 -Exactly -ParameterFilter {
            $Text -match 'انطلاق القمة' -and $Text -match 'breaking-news'
        }
    }

    It 'stays quiet about copy it never recorded' {
        # Entries written before the values field existed must not render an empty
        # line that reads as "this banner was blank".
        Add-UserOperationHistory -OperationId two -Action HIDE -Result success -DurationMs 10 `
            -UserId 101 -Layer 6 -Target 'breaking-news'

        Invoke-MyOperationsCommand -ChatId 101 -UserId 101

        Should -Invoke Send-TelegramMessage -Times 1 -Exactly -ParameterFilter { $Text -notmatch '📝' }
    }

    It 'no longer blames a restart for an empty operations screen' {
        Invoke-MyOperationsCommand -ChatId 303 -UserId 303

        Should -Invoke Send-TelegramMessage -Times 1 -Exactly -ParameterFilter {
            $Text -notmatch 'منذ آخر تشغيل' -and $Text -match 'لم تُسجَّل لك أي عملية بعد'
        }
    }
}

Describe 'Quiet runtime orchestration' {
    It 'does not leak periodic helper return values to the terminal' {
        # Every step, not a chosen twelve. Fifteen were left real, and one of
        # them - Update-OutputBlackWatchdog - launches ffmpeg against the
        # source URL in config.example.json, so this "quiet orchestration"
        # test was reaching for the network and waiting out its timeout on
        # every run of the gate. The list is the tick's own, in its order.
        foreach ($step in @(
                'Update-TelegramOutbox',
                'Update-PostShowQueue',
                'Update-SnapshotJobs',
                'Update-RelayWatchdog',
                'Update-AutoHideQueue',
                'Update-TemplateReminderQueue',
                'Update-ScheduleQueue',
                'Update-MojazScheduleQueue',
                'Update-MojazPlayback',
                'Update-MojazTickerReturn',
                'Update-PendingExpiry',
                'Update-NewsDraftExpiry',
                'Update-NewsLockRequest',
                'Update-NewsSheetSync',
                'Update-SnapshotCleanup',
                'Update-UploadCleanup',
                'Update-MojazImageCleanup',
                'Update-OutputBlackWatchdog',
                'Update-MaterialProxyWatchdog',
                'Update-MaterialEndWatchdog',
                'Save-UsageCounts',
                'Save-UserProfiles',
                'Update-CinegyStateWatchdog',
                'Update-StaleOnAirWatchdog',
                'Update-CinegyHealthWatchdog',
                'Update-QuietHoursQueue',
                'Update-AnnouncementQueue',
                'Update-Heartbeat',
                'Update-UsageDigest')) {
            Mock $step { return $true }
        }

        @(Invoke-BridgeTick).Count | Should -Be 0
    }
}

Describe 'Maintenance mode control gate' {
    BeforeEach {
        $script:OriginalMaintenanceMode = Get-Setting 'MaintenanceMode'
        $config.Settings | Add-Member -NotePropertyName MaintenanceMode -NotePropertyValue $true -Force
        Mock Send-TelegramMessage { }
        Mock Show-TitlerTemplate { [pscustomobject]@{ Success = $true; EventId = '{A}' } }
        Mock Hide-TitlerTemplate { [pscustomobject]@{ Success = $true; Error = '' } }
        Mock Get-TemplateStore {
            [pscustomobject]@{ Map = @{ urgent = [pscustomobject]@{ Key='urgent'; Layer=4; Path='urgent.cintitle'; FieldTypes=@{} } }; Order=@('urgent'); Errors=@() }
        }
    }

    AfterEach { $config.Settings | Add-Member -NotePropertyName MaintenanceMode -NotePropertyValue $script:OriginalMaintenanceMode -Force }

    It 'still stops the bulletin on a hide it allows' {
        # The other half of moving the effect below the gate: it must still
        # happen when the gate opens. A guard that only proves the refusal case
        # is satisfied by deleting the effect entirely.
        $config.Settings | Add-Member -NotePropertyName MaintenanceMode -NotePropertyValue $false -Force
        Mock Stop-MojazForLayer { }
        Mock Sync-LayerAfterOperatorAction { }
        Invoke-HideLayer -Layer 4 -ChatId 10 -UserId 10 | Out-Null
        Should -Invoke Stop-MojazForLayer -Times 1 -Exactly
    }

    It 'still stops the bulletin on an exit it allows' {
        $config.Settings | Add-Member -NotePropertyName MaintenanceMode -NotePropertyValue $false -Force
        Mock Stop-MojazForLayer { }
        Mock Sync-LayerAfterOperatorAction { }
        Mock Exit-TitlerScene { [pscustomobject]@{ Success = $true; Error = '' } }
        Invoke-ExitLayer -Layer 4 -ChatId 10 -UserId 10 | Out-Null
        Should -Invoke Stop-MojazForLayer -Times 1 -Exactly
    }

    It 'stops no bulletin for a HIDE it refuses' {
        # The gate and the side effect were the wrong way round: a blocked HIDE
        # sends nothing to Cinegy, yet the bulletin was already stopped, marked
        # finished and the ticker recalled - for an operation that never
        # happened, while the scene may still have been walking rows on air.
        Mock Stop-MojazForLayer { }
        Invoke-HideLayer -Layer 4 -ChatId 10 -UserId 10 | Should -BeFalse
        Should -Invoke Stop-MojazForLayer -Times 0 -Exactly
    }

    It 'stops no bulletin for an EXIT it refuses' {
        Mock Stop-MojazForLayer { }
        Invoke-ExitLayer -Layer 4 -ChatId 10 -UserId 10 | Should -BeFalse
        Should -Invoke Stop-MojazForLayer -Times 0 -Exactly
    }

    It 'blocks SHOW before any Cinegy command is sent' {
        $result = Invoke-ShowTemplateResult -Key urgent -ChatId 10 -UserId 10
        $result.Success | Should -BeFalse
        $result.Error | Should -Match 'الصيانة'
        Should -Invoke Show-TitlerTemplate -Times 0 -Exactly
    }

    It 'blocks a normal HIDE before any Cinegy command is sent' {
        Invoke-HideLayer -Layer 4 -ChatId 10 -UserId 10 | Should -BeFalse
        Should -Invoke Hide-TitlerTemplate -Times 0 -Exactly
    }

    It 'blocks starting a new scheduled SHOW' {
        Mock Clear-PendingState { }
        Mock Get-TemplateByIndex { throw 'The schedule flow must stop before loading a template.' }
        Start-ScheduleShowFlow -TemplateIndex 0 -ChatId 10 -UserId 10
        Should -Invoke Get-TemplateByIndex -Times 0 -Exactly
    }

    It 'allows the administrator emergency hide-all override' {
        Mock Test-Admin { $true }
        Mock Get-HideAllTargetLayers { @(4) }
        Mock Invoke-HideLayer { $true }
        Mock Write-BridgeLog { }; Mock Add-AuditEntry { }
        Invoke-HideAllLayers -ChatId 1 -UserId 1
        Should -Invoke Invoke-HideLayer -Times 1 -Exactly -ParameterFilter { $Layer -eq 4 -and $MaintenanceOverride }
    }
}

Describe 'Help guidance' {
    It 'gives an actionable short path for common on-air operations' {
        $help = Get-HelpText

        $help | Should -Match '📋 القوالب ←'
        $help | Should -Match '📅 الجدولة'
        $help | Should -Match 'ظاهر.*خارجي.*مخفي.*غير معروف'
        $help | Should -Match '✏️ تحديث نص ←'
        $help | Should -Match '⏱ عرض مؤقّت'
    }

    It 'hides admin-only guidance from a regular user' {
        Mock Test-Admin { $false }

        $help = Get-HelpText

        $help | Should -Not -Match 'أدوات المشرف'
        $help | Should -Not -Match '🔄 تحديث حالة Cinegy'
    }

    It 'includes admin tools for an administrator' {
        Mock Test-Admin { $true }

        $help = Get-HelpText

        $help | Should -Match 'أدوات المشرف'
        $help | Should -Match '📊 الحالة الكاملة: للمشرف والمالك'
    }
}

Describe 'Simple and full status reports' {
    BeforeEach {
        $script:OnAir.Clear()
        foreach ($service in @('Telegram', 'Cinegy')) {
            $script:HealthHistory[$service].LastSuccess = $null
            $script:HealthHistory[$service].LastError = ''
            $script:HealthHistory[$service].LastErrorAt = $null
        }
        Mock Confirm-TelegramCallback { }
        Mock Test-Authorized { $true }
        Mock Send-TelegramMessage { }
        Mock Get-TemplateStore {
            [pscustomobject]@{ Map = @{ urgent = 1 }; Order = @('urgent'); Errors = @() }
        }
        Mock Get-CinegyLayerDashboard {
            @([pscustomobject]@{
                Layer = 4; Success = $true; IsOnAir = $false; ActiveId = ''; ActiveName = ''
                OutputState = 'Normal'; LicenseState = 'Licensed'; ClientConnected = $true; ClientIdentity = 'Client 1'
            })
        }
        Mock Update-OnAirStateFromCinegy {
            [pscustomobject]@{
                Checked = @(4); Added = @(); Removed = @(); Failed = @()
                LastSuccessfulAt = [datetime]'2026-08-22T11:20:00'
            }
        }
        Mock Invoke-RestMethod { [pscustomobject]@{ ok = $true } }
        Mock Get-MonitorFrame { $null }
        Mock Get-FfmpegPath { 'ffmpeg.exe' }
        Mock Get-AirTelemetryStatus {
            [pscustomobject]@{
                Success = $true; Healthy = $true; SampleCount = 60
                OutputCount = 1500; DroppedCount = 0; NoInputSignal = 0
                MaxReadErrorRate = 0; AverageReadTime = 1.2; MaxHeartbeat = 700
            }
        }
        Mock Get-LiveRelayStatusText { 'متوقف' }
    }

    AfterEach { $script:OnAir.Clear() }

    It 'keeps the public status lightweight while showing the Air server address' {
        Mock Test-Admin { $false }

        Invoke-StatusCommand -ChatId 200 -UserId 200

        Should -Invoke Get-AirTelemetryStatus -Times 0 -Exactly
        Should -Invoke Send-TelegramMessage -Times 1 -Exactly -ParameterFilter {
            # The screen goes out as HTML, so it is read the way the operator
            # sees it rather than through the markup.
            $rendered = ConvertFrom-TelegramHtmlText $Text
            $ChatId -eq 200 -and $ParseMode -eq 'HTML' -and
                $rendered -match 'القناة' -and $rendered -match [regex]::Escape([string]$config.AirServerAddress) -and
                # Relative first, because the question being asked is "is this
                # current?"; the clock time stays in brackets for log comparison.
                $rendered -match 'آخر فحص ناجح: (منذ .+|الآن) \(11:20:00\)' -and $rendered -notmatch 'صحة الخدمات'
        }
    }

    It 'keeps status and Cinegy reconciliation available during maintenance' {
        $original = Get-Setting 'MaintenanceMode'
        try {
            $config.Settings | Add-Member -NotePropertyName MaintenanceMode -NotePropertyValue $true -Force
            Mock Test-Admin { $false }

            Invoke-StatusCommand -ChatId 200 -UserId 200

            Should -Invoke Get-CinegyLayerDashboard -Times 1 -Exactly
            Should -Invoke Update-OnAirStateFromCinegy -Times 1 -Exactly
            Should -Invoke Send-TelegramMessage -Times 1 -Exactly -ParameterFilter { $Text -match 'القناة' }
        }
        finally {
            $config.Settings | Add-Member -NotePropertyName MaintenanceMode -NotePropertyValue $original -Force
        }
    }

    It 'includes the operator identity in the on-air summary so multiple users are visible' {
        $script:UserAliases['777'] = 'مخرج الأخبار'
        $script:OnAir[4] = @{ Key = 'urgent'; At = (Get-Date).AddMinutes(-2); UserId = 777; ActiveId = '{A}'; Source = 'bridge' }
        $script:OnAir[8] = @{ Key = 'ticker'; At = (Get-Date).AddMinutes(-5); UserId = 0; ActiveId = '{B}'; Source = 'cinegy'; CinegyEventName = 'Cinegy Type Layer 8 On' }

        $summary = Get-OnAirSummary

        $summary | Should -Match '🔵.*طبقة 4.*urgent'
        $summary | Should -Match 'Bot.*مخرج الأخبار'
        $summary | Should -Match '🟣.*طبقة 8.*ticker'
        $summary | Should -Match 'Cinegy Air.*Cinegy Type Layer 8 On'
    }

    It 'identifies each live template and layer in the main-menu hide buttons' {
        Mock Test-Admin { $false }
        $script:OnAir[4] = @{ Key = 'urgent'; At = Get-Date; UserId = 777; ActiveId = '{A}'; Source = 'bridge' }
        $script:OnAir[8] = @{ Key = 'ticker'; At = Get-Date; UserId = 0; ActiveId = '{B}'; Source = 'cinegy' }

        $keyboard = Get-MainMenuKeyboard -ChatId 200 -UserId 200
        $labels = @($keyboard.inline_keyboard | ForEach-Object { $_ } | ForEach-Object { $_.text })

        $labels | Should -Contain '🔴 إخفاء 4 · urgent'
        $labels | Should -Contain '🔴 إخفاء 8 · ticker'
    }

    It 'merges layer details and health timings into the administrator full status' {
        Mock Test-Admin { $true }
        $callback = [pscustomobject]@{
            id = 'full-status-1'
            from = [pscustomobject]@{ id = 100 }
            message = [pscustomobject]@{ chat = [pscustomobject]@{ id = 100 } }
            data = 'menu:fullstatus'
        }

        Invoke-CallbackQuery -CallbackQuery $callback

        Should -Invoke Send-TelegramMessage -Times 1 -Exactly -ParameterFilter {
            # The six section headings are bold now, so the assertions read the
            # rendered screen; that the tags are there at all is pinned below.
            $rendered = ConvertFrom-TelegramHtmlText $Text
            $ChatId -eq 100 -and $ParseMode -eq 'HTML' -and
                $rendered -match 'الحالة الكاملة' -and $rendered -match 'Telegram.*ms' -and $rendered -match 'Cinegy.*ms' -and $rendered -match 'طبقة 4' -and
                $rendered -match '📺 المشاهد النشطة' -and $rendered -match '🎛 اتصال Cinegy' -and
                $rendered -match '🩺 صحة الخدمات' -and $rendered -match '⚙️ التشغيل والجدولة' -and $rendered -match '👥 الوصول' -and
                $rendered -match 'وضع المشاهد المختار: Single' -and
                $Text -match '<b>🎛 اتصال Cinegy</b>' -and
                $ReplyMarkup.inline_keyboard[0][0].callback_data -eq 'menu:airwidget'
        }
    }

    It 'includes a manual source probe and monitoring-server state in full status' {
        Mock Test-Admin { $true }
        Mock Get-MonitorFrame { 'monitor-frame.jpg' }
        Mock Get-BridgeFrameLuminance { 120 }
        Mock Remove-Item { }

        Invoke-FullStatusCommand -ChatId 100 -UserId 100

        Should -Invoke Get-MonitorFrame -Times 1 -Exactly
        Should -Invoke Send-TelegramMessage -Times 1 -Exactly -ParameterFilter {
            $Text -match '📡 مراقب المصدر' -and
                $Text -match 'سيرفر المتابعة' -and
                $Text -match 'المصدر الأساسي' -and
                $Text -match 'متاح'
        }
    }

    It 'rejects the legacy health command for a regular user' {
        Mock Test-Admin { $false }

        Invoke-BridgeCommand -Text '/health' -ChatId 200 -UserId 200

        Should -Invoke Get-AirTelemetryStatus -Times 0 -Exactly
        Should -Invoke Send-TelegramMessage -Times 1 -Exactly
    }

    It 'keeps the legacy health command as an administrator alias for full status' {
        Mock Test-Admin { $true }

        Invoke-BridgeCommand -Text '/health' -ChatId 100 -UserId 100

        Should -Invoke Send-TelegramMessage -Times 1 -Exactly -ParameterFilter {
            $ChatId -eq 100 -and $Text -match 'الحالة الكاملة' -and $Text -match 'صحة الخدمات'
        }
    }

    It 'keeps last success and error history inside full status' {
        Mock Test-Admin { $true }
        Invoke-HealthCommand -ChatId 100 -UserId 100

        Mock Invoke-RestMethod { throw 'telegram timeout' }
        Mock Get-AirTelemetryStatus { [pscustomobject]@{ Success = $false; Healthy = $null } }
        Invoke-HealthCommand -ChatId 100 -UserId 100

        Should -Invoke Send-TelegramMessage -Times 1 -Exactly -ParameterFilter {
            $ChatId -eq 100 -and $Text -match 'آخر نجاح' -and $Text -match 'آخر خطأ: telegram timeout'
        }
    }
}

Describe 'Admin diagnostics command' {
    BeforeEach {
        $script:AirOperationCounters = @{ Success = 0; Failed = 0; Blocked = 0 }
        Mock Test-Authorized { $true }
        Mock Test-Admin { $true }
        Mock Send-TelegramMessage { }
        Mock Get-TemplateStore {
            [pscustomobject]@{ Map = @{ a = 1; b = 2 }; Order = @('a', 'b'); Errors = @() }
        }
        Mock Get-AirTelemetryStatus {
            [pscustomobject]@{
                Success = $true; Healthy = $true; SampleCount = 60
                OutputCount = 1500; DroppedCount = 0; NoInputSignal = 0
                MaxReadErrorRate = 0; AverageReadTime = 1.2; MaxHeartbeat = 700
            }
        }
    }

    It 'reports operational state to an admin without exposing the bot token' {
        Invoke-BridgeCommand -Text '/diagnostics' -ChatId 100 -UserId 100

        Should -Invoke Send-TelegramMessage -Times 1 -Exactly -ParameterFilter {
            $Text -match 'تشخيص' -and $Text -match 'Bridge' -and $Text -match 'Cinegy' -and
                $Text -match 'الذاكرة' -and $Text -match 'مساحة القرص' -and $Text -match 'أحجام الملفات' -and
                $Text -match 'نجاح.*فشل.*محظور' -and $Text -notmatch [regex]::Escape([string]$config.BotToken)
        }
    }

    It 'counts successful failed and blocked air operations without reading log files' {
        Mock Write-BridgeLog { }
        Write-AirOperationResult -OperationId a -Action SHOW -Result success -DurationMs 1 -UserId 1 -ChatId 1
        Write-AirOperationResult -OperationId b -Action HIDE -Result failed -DurationMs 1 -UserId 1 -ChatId 1
        Write-AirOperationResult -OperationId c -Action EXIT -Result blocked -DurationMs 1 -UserId 1 -ChatId 1

        $snapshot = Get-BridgeDiagnosticsSnapshot
        $snapshot.AirOperations.Success | Should -Be 1
        $snapshot.AirOperations.Failed | Should -Be 1
        $snapshot.AirOperations.Blocked | Should -Be 1
    }

    It 'warns when free disk or retained runtime storage crosses configured limits' {
        $snapshot = [pscustomobject]@{
            DiskFreeGB = 0.5
            RuntimeStorageBytes = 120MB
            BackupStorageBytes = 80MB
        }

        $warnings = @(Get-DiagnosticWarnings -Snapshot $snapshot -DiskFreeWarningGB 2 -RuntimeStorageWarningMB 100 -BackupStorageWarningMB 50)
        $warnings.Count | Should -Be 3
        $warnings -join ' ' | Should -Match 'القرص'
        $warnings -join ' ' | Should -Match 'السجلات'
        $warnings -join ' ' | Should -Match 'النسخ'
    }

    It 'removes user and chat identifiers as well as secrets from diagnostic text' {
        $safe = Protect-DiagnosticText "AIR_OP user=123456 chat=987654 token=123456:ABCDEFGHIJKLMNOPQRSTUVWXYZ12345 user 55555 from 44444"

        $safe | Should -Not -Match '123456|987654|55555|44444|ABCDEFGHIJKLMNOPQRSTUVWXYZ'
        $safe | Should -Match 'user=\*\*\*|chat=\*\*\*|user \*\*\*|from \*\*\*'
    }
}

Describe 'Administrator log cleanup' {
    BeforeEach {
        $script:PendingState.Clear()
        $script:auditFile = Join-Path $TestDrive 'audit.jsonl'
        $script:logPath = Join-Path $TestDrive 'bridge.log'
        $script:logDir = $TestDrive
        Set-Content -LiteralPath $script:auditFile -Value '{"old":"audit"}'
        Set-Content -LiteralPath $script:logPath -Value 'old runtime line'
        Set-Content -LiteralPath (Join-Path $TestDrive 'bridge.1.log') -Value 'old rotated line'
        Set-Content -LiteralPath (Join-Path $TestDrive 'relay-stderr.log') -Value 'old relay error'
        Set-Content -LiteralPath (Join-Path $TestDrive 'onair.json') -Value '{"live":true}'
        Mock Test-Admin { $true }
        Mock Test-CallbackAdmin { $true }
        Mock Confirm-TelegramCallback { }
        Mock Send-TelegramMessage { }
    }

    It 'requires a fresh per-admin confirmation before deleting a log' {
        Request-DiagnosticLogClear -Kind runtime -ChatId 100 -UserId 100

        (Get-Content -LiteralPath $script:logPath -Raw) | Should -Match 'old runtime'
        $state = Get-PendingState -ChatId 100
        $state.Mode | Should -Be 'diagnostic_log_clear'
        $state.Kind | Should -Be 'runtime'
        $state.UserId | Should -Be 100
    }

    It 'clears the current and rotated runtime logs but preserves the audit trail' {
        Clear-DiagnosticLog -Kind runtime -UserId 100 | Should -BeTrue

        (Get-Content -LiteralPath $script:logPath -Raw) | Should -Not -Match 'old runtime'
        Test-Path -LiteralPath (Join-Path $TestDrive 'bridge.1.log') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $TestDrive 'relay-stderr.log') | Should -BeFalse
        (Get-Content -LiteralPath (Join-Path $TestDrive 'onair.json') -Raw) | Should -Match 'live'
        (Get-Content -LiteralPath $script:auditFile -Raw) | Should -Match 'log_clear'
    }

    It 'clears old audit entries and creates a new record identifying the cleanup operation' {
        Clear-DiagnosticLog -Kind audit -UserId 100 | Should -BeTrue

        $content = Get-Content -LiteralPath $script:auditFile -Raw
        $content | Should -Not -Match 'old.*audit'
        $record = $content | ConvertFrom-Json
        $record.event | Should -Be 'log_clear'
        $record.target | Should -Be 'audit'
    }
}

Describe 'Redacted diagnostic bundle' {
    BeforeEach {
        $script:logDir = Join-Path $TestDrive 'bundle-runtime'
        New-Item -ItemType Directory -Path $script:logDir -Force | Out-Null
        $script:logPath = Join-Path $script:logDir 'bridge.log'
        Set-Content -LiteralPath $script:logPath -Value @(
            '2026-08-22 [INFO] AIR_OP user=123456 chat=987654 target="ticker"'
            '2026-08-22 [ERROR] token 123456:ABCDEFGHIJKLMNOPQRSTUVWXYZ12345 from 55555'
        )
    }

    It 'contains only a health summary and redacted recent runtime lines' {
        $bundle = New-DiagnosticBundle
        $extract = Join-Path $TestDrive 'bundle-extracted'
        [IO.Compression.ZipFile]::ExtractToDirectory($bundle, $extract)

        @(Get-ChildItem -LiteralPath $extract -File).Name | Sort-Object | Should -Be @('recent-runtime.log', 'summary.json')
        $allText = (Get-Content -LiteralPath (Join-Path $extract 'summary.json') -Raw) + "`n" +
            (Get-Content -LiteralPath (Join-Path $extract 'recent-runtime.log') -Raw)
        $allText | Should -Not -Match '123456|987654|55555|ABCDEFGHIJKLMNOPQRSTUVWXYZ'
        $allText | Should -Not -Match 'BotToken|AllowedUserIds|onair'
        $allText | Should -Match 'user=\*\*\*|chat=\*\*\*'
    }

    It 'is available only through the administrator command' {
        Mock Test-Admin { $true }
        Mock New-DiagnosticBundle { Join-Path $TestDrive 'diagnostics.zip' }
        Mock Send-TelegramDocument { $true }
        Mock Remove-Item { }

        Invoke-DiagnosticBundleCommand -ChatId 100 -UserId 100

        Should -Invoke Send-TelegramDocument -Times 1 -Exactly -ParameterFilter { $ChatId -eq 100 -and $FilePath -match 'diagnostics\.zip$' }
    }
}

Describe 'Operator log screens survive a restart' {
    BeforeEach {
        $script:OriginalAuditFileForRestoreTest = $script:auditFile
        $script:auditFile = Join-Path $TestDrive "audit-restore-$([guid]::NewGuid().ToString('N')).jsonl"
        $script:AuditTrail = [System.Collections.Generic.List[string]]::new()
        $script:UserOperationHistory = @{}
        Mock Write-BridgeLog { }
        Mock Get-AuditArchiveFiles { @() }
    }

    AfterEach {
        $script:auditFile = $script:OriginalAuditFileForRestoreTest
        $script:AuditTrail = [System.Collections.Generic.List[string]]::new()
        $script:UserOperationHistory = @{}
    }

    It 'rebuilds the 📜 screen from the activity records on disk' {
        Add-Content -LiteralPath $script:auditFile -Encoding utf8 -Value @(
            (@{ timestampUtc = '2099-08-21T07:00:00.0000000Z'; event = 'activity'; message = 'عرض القالب urgent' } | ConvertTo-Json -Compress)
            (@{ timestampUtc = '2099-08-21T07:05:00.0000000Z'; event = 'air_control'; action = 'SHOW'; userId = 20; result = 'success' } | ConvertTo-Json -Compress)
            (@{ timestampUtc = '2099-08-21T07:10:00.0000000Z'; event = 'activity'; message = 'إخفاء الطبقة 4' } | ConvertTo-Json -Compress)
        )

        Import-AuditTrail

        $script:AuditTrail.Count | Should -Be 2
        $script:AuditTrail[0] | Should -Match 'عرض القالب urgent'
        $script:AuditTrail[1] | Should -Match 'إخفاء الطبقة 4'
        # air_control belongs to the 🧾 screen, not this one.
        ($script:AuditTrail -join "`n") | Should -Not -Match 'SHOW'
    }

    It 'rebuilds 🧾 عملياتي per user with the fields the screen prints' {
        Add-Content -LiteralPath $script:auditFile -Encoding utf8 -Value @(
            (@{ timestampUtc = '2099-08-21T07:00:00.0000000Z'; event = 'air_control'; operationId = 'air-1'; action = 'SHOW'; result = 'success'; userId = 101; layer = 4; target = 'urgent'; durationMs = 120 } | ConvertTo-Json -Compress)
            (@{ timestampUtc = '2099-08-21T07:01:00.0000000Z'; event = 'air_control'; operationId = 'air-2'; action = 'HIDE'; result = 'failed'; userId = 202; layer = 7; target = 'lower'; durationMs = 90 } | ConvertTo-Json -Compress)
            (@{ timestampUtc = '2099-08-21T07:02:00.0000000Z'; event = 'activity'; message = 'ليست عملية تحكم' } | ConvertTo-Json -Compress)
        )

        Import-UserOperationHistory

        $first = @(Get-UserOperationHistory -UserId 101)
        $first.Count | Should -Be 1
        $first[0].Action | Should -Be 'SHOW'
        $first[0].Target | Should -Be 'urgent'
        $first[0].Layer | Should -Be 4
        $first[0].DurationMs | Should -Be 120
        $first[0].Result | Should -Be 'success'

        @(Get-UserOperationHistory -UserId 202).Count | Should -Be 1
        @(Get-UserOperationHistory -UserId 999).Count | Should -Be 0
    }

    It 'keeps a UTC stamp from drifting when it is restored for display' {
        Add-Content -LiteralPath $script:auditFile -Encoding utf8 -Value (
            @{ timestampUtc = '2099-08-21T07:00:00.0000000Z'; event = 'air_control'; action = 'SHOW'; result = 'success'; userId = 101; layer = 4; target = 'urgent'; durationMs = 10 } | ConvertTo-Json -Compress)

        Import-UserOperationHistory

        $expected = ([datetime]'2099-08-21T07:00:00Z').ToLocalTime()
        (@(Get-UserOperationHistory -UserId 101)[0].At) | Should -Be $expected
    }

    It 'leaves both screens empty when no audit file exists yet' {
        Import-AuditTrail
        Import-UserOperationHistory

        $script:AuditTrail.Count | Should -Be 0
        $script:UserOperationHistory.Keys.Count | Should -Be 0
    }
}

Describe 'Bridge lifecycle notifications' {
    BeforeEach {
        $script:RuntimeState.Monitoring.TelegramConnectionState = 'unknown'
        $script:HealthHistory.Telegram.FailureCount = 0
        $script:HealthHistory.Telegram.OutageStartedAt = $null
        $script:HealthHistory.Telegram.AlertSent = $false
        Mock Get-SettingInt { 2 }
        Mock Send-AdminBroadcast { }
        Mock Write-BridgeLog { }
    }

    It 'alerts only after the Telegram failure threshold and sends one recovery notification' {
        Set-TelegramConnectionState -Connected:$false -ErrorMessage 'timeout'
        Should -Invoke Send-AdminBroadcast -Times 0 -Exactly
        Set-TelegramConnectionState -Connected:$false -ErrorMessage 'timeout again'
        Set-TelegramConnectionState -Connected:$false -ErrorMessage 'timeout third'
        Set-TelegramConnectionState -Connected:$true

        Should -Invoke Send-AdminBroadcast -Times 2 -Exactly
        Should -Invoke Send-AdminBroadcast -Times 1 -Exactly -ParameterFilter { $Text -match 'استعاد.*Telegram' }
        $script:HealthHistory.Telegram.FailureCount | Should -Be 0
        $script:HealthHistory.Telegram.OutageStartedAt | Should -BeNullOrEmpty
    }

    It 'notifies admins when the bridge starts' {
        Send-BridgeStartupNotification

        Should -Invoke Send-AdminBroadcast -Times 1 -Exactly -ParameterFilter { $Text -match 'بدأ تشغيل' -and $Text -match $script:BridgeVersion }
    }
}

Describe 'Administrator tools grouping' {
    BeforeEach { $script:OnAir = @{} }

    It 'keeps settings and access requests one tap away for an administrator' {
        Mock Test-Admin { $true }
        $flat = @((Get-MainMenuKeyboard -ChatId 100 -UserId 100).inline_keyboard |
                ForEach-Object { @($_) | ForEach-Object { $_['callback_data'] } })

        $flat | Should -Contain 'menu:settings'
        $flat | Should -Contain 'menu:pending'
        $flat | Should -Contain 'menu:admintools'
    }

    It 'moves the rarely used configuration off the main menu' {
        Mock Test-Admin { $true }
        $flat = @((Get-MainMenuKeyboard -ChatId 100 -UserId 100).inline_keyboard |
                ForEach-Object { @($_) | ForEach-Object { $_['callback_data'] } })

        foreach ($moved in @('menu:usersadmin', 'menu:presetsadmin', 'menu:templatesadmin', 'menu:audit', 'menu:diagnostics')) {
            $flat | Should -Not -Contain $moved
        }
    }

    It 'still reaches every moved entry from the tools screen, with a way back' {
        Mock Test-Admin { $true }
        Mock Get-RunningRelayProcess { $null }
        $top = @((Get-AdminToolsKeyboard).inline_keyboard |
                ForEach-Object { @($_) | ForEach-Object { $_['callback_data'] } })
        $top | Should -Contain 'menu:main'

        # Each moved entry now sits one tap deeper, inside its category - the
        # top-level picker only carries the four category buttons.
        $byCategory = @{
            usersadmin = 'users'; presetsadmin = 'content'; templatesadmin = 'content'
            audit = 'health'; diagnostics = 'health'
        }
        foreach ($moved in $byCategory.Keys) {
            $flat = @((Get-AdminToolsCategoryKeyboard -Category $byCategory[$moved] -ChatId 100 -UserId 100).inline_keyboard |
                    ForEach-Object { @($_) | ForEach-Object { $_['callback_data'] } })
            $flat | Should -Contain "menu:$moved"
        }
    }

    It 'shows no administrator surface at all to an operator' {
        Mock Test-Admin { $false }
        $flat = @((Get-MainMenuKeyboard -ChatId 200 -UserId 200).inline_keyboard |
                ForEach-Object { @($_) | ForEach-Object { $_['callback_data'] } })

        $flat | Should -Not -Contain 'menu:admintools'
        $flat | Should -Not -Contain 'menu:settings'
    }

    It 'shows access-request approval to administrators and the owner only' {
        $script:DefaultSettings['EnableSelfServiceRequests'] | Should -BeTrue
        $oldAdminUsers = @(Get-JsonProp $config 'AdminUserIds')
        $oldAdminChats = @(Get-JsonProp $config 'AdminChatIds')
        $oldOwners = @(Get-JsonProp $config 'OwnerUserIds')
        try {
            $config | Add-Member -NotePropertyName AdminUserIds -NotePropertyValue @(100) -Force
            $config | Add-Member -NotePropertyName AdminChatIds -NotePropertyValue @(100) -Force
            $config | Add-Member -NotePropertyName OwnerUserIds -NotePropertyValue @(101) -Force
            $script:PendingApprovals = @{ 555 = @{ UserId = 555 } }

            $adminFlat = @((Get-MainMenuKeyboard -ChatId 100 -UserId 100).inline_keyboard |
                    ForEach-Object { @($_) | ForEach-Object { $_['callback_data'] } })
            $adminFlat | Should -Contain 'menu:pending'

            $ownerFlat = @((Get-MainMenuKeyboard -ChatId 101 -UserId 101).inline_keyboard |
                    ForEach-Object { @($_) | ForEach-Object { $_['callback_data'] } })
            $ownerFlat | Should -Contain 'menu:pending'

            $operatorFlat = @((Get-MainMenuKeyboard -ChatId 200 -UserId 200).inline_keyboard |
                    ForEach-Object { @($_) | ForEach-Object { $_['callback_data'] } })
            $operatorFlat | Should -Not -Contain 'menu:pending'
        }
        finally {
            $config | Add-Member -NotePropertyName AdminUserIds -NotePropertyValue $oldAdminUsers -Force
            $config | Add-Member -NotePropertyName AdminChatIds -NotePropertyValue $oldAdminChats -Force
            $config | Add-Member -NotePropertyName OwnerUserIds -NotePropertyValue $oldOwners -Force
            $script:PendingApprovals = @{}
        }
    }
}

Describe 'What is new and help content' {
    BeforeEach { $script:OnAir = @{} }

    It 'leads with the running version so an operator can tell which build they are on' {
        Get-WhatsNewText | Should -Match ([regex]::Escape($script:BridgeVersion))
    }

    It 'sends the release notes as HTML and keeps every tag inside one line' {
        Mock Send-TelegramMessage { $script:sentText = $Text }
        Mock Get-MainMenuKeyboard { @{ inline_keyboard = @() } }

        Send-TelegramPagedText -ChatId 100 -Parts @(Get-WhatsNewParts)[0] -ParseMode HTML

        $script:sentText | Should -Match '<b>'
        Should -Invoke Send-TelegramMessage -Times 1 -Exactly -ParameterFilter { $ParseMode -eq 'HTML' }
        # A line-boundary split cuts between lines, so a tag that opens on one
        # line and closes on another is the one thing that cannot survive it.
        foreach ($line in (Get-WhatsNewText -split "`n")) {
            (([regex]::Matches($line, '<[a-z]')).Count) | Should -Be (([regex]::Matches($line, '</[a-z]')).Count)
        }
    }

    It 'describes changes in operator terms, not function names' {
        $text = Get-WhatsNewText
        $text | Should -Match 'على الهواء'
        $text | Should -Not -Match 'Get-|Invoke-|\$script:'
    }

    It 'keeps the newest release first' {
        $text = Get-WhatsNewText
        # Anchored on the section marker: the header also carries the running version.
        $text.IndexOf('▪️ 5.1.0') | Should -BeLessThan $text.IndexOf('▪️ 5.0.0')
    }

    It 'is reachable from the menu and as a command' {
        $flat = @((Get-MainMenuKeyboard -ChatId 101 -UserId 101).inline_keyboard |
                ForEach-Object { @($_) | ForEach-Object { $_['callback_data'] } })
        $flat | Should -Contain 'menu:whatsnew'
        @($script:BotCommandList | ForEach-Object { $_.command }) | Should -Contain 'whatsnew'
    }

    It 'tells an operator about the freshness warning they will actually see' {
        Mock Test-Admin { $false }
        Get-HelpText -ChatId 200 -UserId 200 | Should -Match 'آخر مرة'
    }

    It 'shows administrators the tools screen and the self-test, and operators neither' {
        Mock Test-Admin { $true }
        $admin = Get-HelpText -ChatId 100 -UserId 100
        $admin | Should -Match 'أدوات الإدارة'
        $admin | Should -Match 'فحص المسار الحي'

        Mock Test-Admin { $false }
        $operator = Get-HelpText -ChatId 200 -UserId 200
        $operator | Should -Not -Match 'أدوات الإدارة'
        $operator | Should -Not -Match 'الأمر الخام'
    }

    It 'fits Telegram message limits without relying on chunking' {
        Mock Test-Admin { $true }
        # The full guide is every chapter end to end and outgrew one message,
        # so its button pages it; the screen an operator actually opens is a
        # chapter, and Bridge.Help.Tests keeps those inside the limit.
        # The release notes now lead with the newest versions and put the rest
        # behind 📄 المزيد, so it is the first screen that must fit, not the
        # whole history - which grows with every release and eventually would
        # not.
        @(Get-WhatsNewParts)[0].Length | Should -BeLessThan 4096
    }

    It 'leads with the newest three versions and holds the rest back' {
        $parts = @(Get-WhatsNewParts)

        $parts.Count | Should -Be 2
        $parts[0] | Should -Match ([regex]::Escape($script:BridgeVersion))
        # The oldest summary belongs to the part nobody has to read.
        $parts[0] | Should -Not -Match '4\.x'
        $parts[1] | Should -Match '4\.x'
    }

    It 'says nothing rather than throwing when there is nothing to say' {
        # Found in the pre-release audit: an empty body made Split-TelegramText
        # return no chunks, and indexing an empty array throws under
        # StrictMode before Telegram ever gets a chance to reject it.
        Mock Send-TelegramMessage { }

        { Send-TelegramPagedText -ChatId 100 -Text '' } | Should -Not -Throw
        { Send-TelegramPagedText -ChatId 100 -Parts @('', '') } | Should -Not -Throw
        Should -Invoke Send-TelegramMessage -Times 0 -Exactly
    }

    It 'routes the promote and demote callbacks to the right user id' {
        Get-CallbackArg 'usr:promote:122238225' 'usr:promote:' | Should -Be '122238225'
        Get-CallbackArg 'usr:demote:7275359265' 'usr:demote:' | Should -Be '7275359265'
    }

    It 'sends everything in one message when it already fits' {
        Mock Send-TelegramMessage { }
        Send-TelegramPagedText -ChatId 100 -Text 'قصير'

        Should -Invoke Send-TelegramMessage -Times 1 -Exactly -ParameterFilter { -not $ReplyMarkup }
    }

    It 'offers المزيد for the rest, and the caller keyboard with the last part' {
        Mock Send-TelegramMessage { }
        Send-TelegramPagedText -ChatId 100 -Parts @('الجزء الأول', 'الجزء الثاني') -ReplyMarkup @{ inline_keyboard = @() }

        Should -Invoke Send-TelegramMessage -Times 1 -Exactly -ParameterFilter {
            $Text -eq 'الجزء الأول' -and ($ReplyMarkup.inline_keyboard[0][0].callback_data -eq 'more:next')
        }

        Send-TelegramPagedChunk -ChatId 100 | Should -BeTrue
        Should -Invoke Send-TelegramMessage -Times 1 -Exactly -ParameterFilter { $Text -eq 'الجزء الثاني' }
        # Exhausted: a second tap has nothing left to give.
        Send-TelegramPagedChunk -ChatId 100 | Should -BeFalse
    }
}

Describe 'Usage digest' {
    It 'ranks the busiest templates first' {
        $script:UsageCounts = @{ 'ticker' = 3; 'lower-third' = 11; 'bug' = 7 }
        $script:TemplateLastUsed = @{}
        $text = ConvertFrom-TelegramHtmlText (Get-UsageDigestText)
        $text.IndexOf('lower-third') | Should -BeLessThan $text.IndexOf('bug')
        $text.IndexOf('bug') | Should -BeLessThan $text.IndexOf('ticker')
    }

    It 'says plainly when nothing has been used yet' {
        $script:UsageCounts = @{}
        ConvertFrom-TelegramHtmlText (Get-UsageDigestText) | Should -Match 'لم تُستخدم'
    }

    It 'reports failures and refusals, and points at the audit log' {
        $script:UsageCounts = @{ 'ticker' = 1 }
        $script:AirOperationCounters = @{ Success = 10; Failed = 2; Blocked = 1 }
        $text = ConvertFrom-TelegramHtmlText (Get-UsageDigestText)
        # The outcome breakdown is one line per outcome now, quoted under
        # the two figures the screen is opened for.
        $text | Should -Match 'فاشلة — 2'
        $text | Should -Match 'مرفوضة — 1'
        $text | Should -Match 'السجل'
    }

    It 'stays quiet about the audit log when nothing went wrong' {
        $script:UsageCounts = @{ 'ticker' = 1 }
        $script:AirOperationCounters = @{ Success = 4; Failed = 0; Blocked = 0 }
        ConvertFrom-TelegramHtmlText (Get-UsageDigestText) | Should -Not -Match 'راجع 📜'
    }

    It 'counts uses the way Arabic counts them' {
        # The live report printed "8 مرة" and "5 مرة" in one ranking.
        $script:UsageCounts = @{ 'a' = 8; 'b' = 5; 'c' = 2; 'd' = 1; 'e' = 359 }
        $script:TemplateLastUsed = @{}
        $text = ConvertFrom-TelegramHtmlText (Get-UsageDigestText)
        $text | Should -Match '8 مرات'
        $text | Should -Match '5 مرات'
        $text | Should -Match 'مرتين'
        $text | Should -Match '1 مرة'
        $text | Should -Match '359 مرة'
        $text | Should -Not -Match '8 مرة[^ت]'
    }

    It 'labels the ranking cumulative and keeps the breakdown with its own period' {
        # UsageCounts survives restarts while the outcome counters do not, so
        # the leader can outnumber the week; and the breakdown counts the run,
        # not the week. The live report labelled neither, reading as broken.
        $script:UsageCounts = @{ 'urgent' = 359 }
        $script:TemplateLastUsed = @{}
        $script:AirOperationCounters = @{ Success = 8; Failed = 0; Blocked = 0 }
        $text = ConvertFrom-TelegramHtmlText (Get-UsageDigestText)
        $text | Should -Match 'تراكمي'
        $text.IndexOf('مرفوضة') | Should -BeLessThan $text.IndexOf('آخر 7 أيام')
        $text.IndexOf('منذ آخر تشغيل') | Should -BeLessThan $text.IndexOf('مرفوضة')
    }

    It 'counts operations the way Arabic counts them' {
        $script:UsageCounts = @{ 'ticker' = 1 }
        $script:AirOperationCounters = @{ Success = 8; Failed = 0; Blocked = 0 }
        ConvertFrom-TelegramHtmlText (Get-UsageDigestText) | Should -Match '8 عمليات'
    }

    It 'separates changed settings into a readable escaped list' {
        Mock Get-TemplateStore { [pscustomobject]@{ Map = @{} } }
        $name = 'EnableAnnouncements'
        $oldValue = Get-JsonProp $config.Settings $name
        try {
            Set-JsonProp $config.Settings $name (-not [bool]$oldValue)
            $text = Get-UsageDigestText
        }
        finally {
            Set-JsonProp $config.Settings $name $oldValue
        }
        $text | Should -Match '<b>إعدادات معدّلة عن الافتراضي</b>'
        $text | Should -Match '<blockquote>• <code>'
        $text | Should -Not -Match 'إعدادات معدّلة عن الافتراضي: .*<code>.*<code>'
    }

    It 'keeps the outcome lines together and the hidden-count bullet tidy' {
        # The catalogue entry carried a literal line break AND `n between the
        # outcome lines, so the live digest showed a blank line after each;
        # and the cap tail's leading space doubled behind its bullet.
        $script:UsageCounts = @{ 'urgent' = 3 }
        $script:AirOperationCounters = @{ Success = 2; Failed = 0; Blocked = 0 }
        $text = Get-UsageDigestText
        $text | Should -Not -Match "ناجحة — 2\r?\n\r?\n"
        $text | Should -Not -Match "فاشلة — 0\r?\n\r?\n"
        $text | Should -Not -Match '•  '
        $text | Should -Not -Match "يوميًا\r?\n\r?\n\r?\n"
    }

    It 'names an expired access request in Arabic, never by its state key' {
        Get-AbandonedDraftLabel -State @{ Mode = 'access_request_name' } | Should -Be 'طلب صلاحية'
        Get-AbandonedDraftLabel -State @{ Mode = 'some_future_flow' } | Should -Be 'غير مصنّف'
        $script:AbandonedDrafts = @{ 'طلب صلاحية' = 1 }
        $digest = Get-UsageDigestText
        $digest | Should -Match 'طلب صلاحية — 1 مرة'
        $digest | Should -Not -Match 'access_request_name'
        $script:AbandonedDrafts = @{}
    }
}

Describe 'Web editorial settings review' {
    It 'projects an editable catalogue from Bot metadata, effective bounds and reviewed-only authority' {
        $ids = @(Get-WebAdminEditableSettingId)
        $ids.Count | Should -Be 21
        foreach ($name in @('NewsMaxItems', 'NewsDraftTimeoutMinutes', 'UrgentBoardTotalSeconds', 'MojazRowFrames',
                'TemplateReminderFollowUpMinutes', 'SchedulePreNotifyMinutes', 'MojazScheduleNoticeSeconds')) {
            $setting = Get-WebAdminEditableSettingView -Name $name
            $bounds = Get-SettingBounds -Name $name
            $source = $script:SettingSchema | Where-Object Name -CEQ $name
            $setting.editable | Should -BeTrue
            $setting.kind | Should -Be 'integer'
            $setting.minimum | Should -Be $bounds.Minimum
            $setting.maximum | Should -Be $bounds.Maximum
            $setting.unit | Should -BeExactly $source.Unit
        }
        (Get-WebAdminEditableSettingView -Name 'MojazNotifyOnFinish').kind | Should -Be 'boolean'
        @(Get-WebAdminSettingView | ForEach-Object { $_.id } | Group-Object | Where-Object Count -gt 1).Count | Should -Be 0
        (Get-WebAdminSettingView | Where-Object id -eq 'EnableUrgentBoard').editable | Should -BeFalse
        foreach ($denied in @('BotToken', 'TemplateBasePath', 'AllowRemoteRestart', 'EnableLiveRelay', 'EnableUrgentBoard', 'mojazRowFrames')) {
            $ids | Where-Object { $_ -ceq $denied } | Should -BeNullOrEmpty
        }
    }

    It 'reviews reminders and editorial controls with native limits and fails closed on mixed invalid imports' {
        Mock Test-Authorized { $true }
        Mock Test-Admin { $true }
        Mock Get-Setting { 5 } -ParameterFilter { $Name -eq 'TemplateReminderFollowUpMinutes' }
        Mock Get-Setting { 9 } -ParameterFilter { $Name -eq 'UrgentBoardIntervalSeconds' }
        $reminder = New-WebAdminSettingReview -Arguments @{ actor = 6100; id = 'TemplateReminderFollowUpMinutes'; value = 0L }
        $reminder.ok | Should -BeTrue
        $reminder.data.value | Should -Be 0
        $reminder.data.setting.unit | Should -BeExactly 'دقيقة'
        $plan = Get-WebAdminSettingsImportPlan -Requested @{ TemplateReminderFollowUpMinutes = 0L; UrgentBoardIntervalSeconds = 3600L }
        $plan.changes.Count | Should -Be 2
        $plan.after.UrgentBoardIntervalSeconds | Should -Be 3600
        (Get-WebAdminSettingsImportPlan -Requested @{ UrgentBoardIntervalSeconds = 3601L }).error | Should -Be 'settings_import_invalid'
        (Get-WebAdminSettingsImportPlan -Requested @{ TemplateReminderFollowUpMinutes = 0L; BotToken = $true }).error | Should -Be 'settings_import_invalid'
        (Get-WebAdminSettingsImportPlan -Requested @{ TemplateReminderFollowUpMinutes = '5' }).error | Should -Be 'settings_import_invalid'
        (New-WebAdminSettingReview -Arguments @{ actor = 6100; id = 'TemplateReminderFollowUpMinutes'; enabled = $true; value = 0L }).error | Should -Be 'setting_invalid'
        (New-WebAdminSettingReview -Arguments @{ actor = 6100; id = 'UrgentBoardIntervalSeconds'; value = 3601L }).error | Should -Be 'setting_invalid'
    }

    It 'reuses the active board guard during review and confirm while allowing unrelated partial edits' {
        Mock Test-Authorized { $true }
        Mock Test-Admin { $true }
        Mock Test-UrgentBoardTimingBusy { $false }
        Mock Get-Setting { 8 } -ParameterFilter { $Name -eq 'UrgentBoardIntervalSeconds' }
        Mock Get-Setting { 5 } -ParameterFilter { $Name -eq 'TemplateReminderFollowUpMinutes' }
        Mock Save-Config { throw 'This fixture must not persist settings' }
        $review = New-WebAdminSettingReview -Arguments @{ actor = 6302; id = 'UrgentBoardIntervalSeconds'; value = 12 }
        $batch = New-WebAdminSettingsImportReview -Arguments @{ actor = 6302; settings = @{ UrgentBoardIntervalSeconds = 12 } }
        Mock Test-UrgentBoardTimingBusy { $true }
        (Complete-WebAdminSettingReview -Arguments @{ actor = 6302; id = 'UrgentBoardIntervalSeconds'; review = $review.data.review }).error | Should -Be 'urgent_timing_active'
        (Complete-WebAdminSettingsImportReview -Arguments @{ actor = 6302; review = $batch.data.review }).error | Should -Be 'urgent_timing_active'
        (New-WebAdminSettingReview -Arguments @{ actor = 6302; id = 'UrgentBoardIntervalSeconds'; value = 12 }).error | Should -Be 'urgent_timing_active'
        $unrelated = Get-WebAdminSettingsImportPlan -Requested @{ UrgentBoardIntervalSeconds = 8; TemplateReminderFollowUpMinutes = 0 }
        @($unrelated.changes.Name) | Should -Be @('TemplateReminderFollowUpMinutes')
        Should -Invoke Save-Config -Times 0 -Exactly
    }

    It 'changes only reviewed editorial keys in a synthetic configuration and refuses a stale value' {
        $path = Join-Path $TestDrive 'editorial-reviewed-config.json'
        $fixture = @{
            BotToken = 'fixture-only'
            OperatorFixture = 'disk-owned'
            Settings = @{ UrgentBoardIntervalSeconds = 9; TemplateReminderFollowUpMinutes = 5; Unreviewed = $true }
        }
        $fixture | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $path
        Mock Protect-BridgePathAcl {}
        Mock Protect-BridgeConfigurationAcl {}
        Mock Get-Setting { 9 } -ParameterFilter { $Name -eq 'UrgentBoardIntervalSeconds' }
        Mock Get-Setting { 5 } -ParameterFilter { $Name -eq 'TemplateReminderFollowUpMinutes' }
        $plan = Get-WebAdminSettingsImportPlan -Requested @{ UrgentBoardIntervalSeconds = 12; TemplateReminderFollowUpMinutes = 0 }
        Save-Config -Path $path -ReviewedPatch $plan.after -ReviewedExpected $plan.before
        $script:LastConfigSaveFailed | Should -BeFalse
        $disk = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
        $disk.Settings.UrgentBoardIntervalSeconds | Should -Be 12
        $disk.Settings.TemplateReminderFollowUpMinutes | Should -Be 0
        $disk.Settings.Unreviewed | Should -BeTrue
        $disk.OperatorFixture | Should -Be 'disk-owned'
        Save-Config -Path $path -ReviewedPatch $plan.after -ReviewedExpected $plan.before
        $script:LastConfigSaveConflict | Should -BeTrue
    }
}

Describe 'Administrator restart' {
    BeforeEach {
        $script:RestartRequested = $false
        $script:OnAir = @{}
        Mock Test-Admin { $true }
        Mock Send-TelegramMessage {}
        Mock Add-AuditEntry {}
        Mock Write-BridgeLog {}
        Mock Get-AdminToolsKeyboard { @{ inline_keyboard = @() } }
        Mock Get-Setting { $true } -ParameterFilter { $Name -eq 'AllowRemoteRestart' }
        Mock Get-BridgeSupervisor { [pscustomobject]@{ Name = 'nssm.exe'; Supervised = $true } }
    }
    AfterAll { $script:RestartRequested = $false }

    It 'checks Web restart readiness without changing restart intent or exposing process details' {
        Mock Test-Authorized { $UserId -in 100, 300 }
        Mock Test-Admin { $UserId -in 100, 200 }
        Mock Get-BridgeSupervisor { @{ Name = 'synthetic-supervisor.exe'; Supervised = $true } }
        Mock Get-BridgeRelaunchCommand { throw 'An available supervisor takes precedence' }
        Mock Start-Process { throw 'The readiness check does not start a process' }
        Mock Stop-Process { throw 'The readiness check does not stop a process' }
        $previous = $script:RestartSelfRelaunch
        $script:OnAir[4] = @{ Key = 'fixture-scene-name'; UserId = 44 }
        try {
            foreach ($actor in 0, 200, 300) {
                (Get-WebRestartReadiness -Arguments @{ actor = $actor }).error | Should -Be 'forbidden'
            }
            Should -Invoke Get-BridgeSupervisor -Times 0 -Exactly
            $probe = Get-WebRestartReadiness -Arguments @{ actor = 100 } -Now ([datetimeoffset]'2026-11-21T18:00:00Z')
            $probe.data.state | Should -Be 'supervisor-reported'
            $probe.data.activeScenes | Should -Be 1
            $probe.data.checkedAt | Should -Be ([datetimeoffset]'2026-11-21T18:00:00Z').ToUnixTimeMilliseconds()
            $probe | ConvertTo-Json -Depth 5 | Should -Not -Match 'synthetic-supervisor|fixture-scene-name'
            $script:RestartRequested | Should -BeFalse
            $script:RestartSelfRelaunch | Should -Be $previous
            Should -Invoke Get-BridgeRelaunchCommand -Times 0 -Exactly
            Should -Invoke Start-Process -Times 0 -Exactly
            Should -Invoke Stop-Process -Times 0 -Exactly
            Should -Invoke Send-TelegramMessage -Times 0 -Exactly
        }
        finally { $script:RestartSelfRelaunch = $previous }
    }

    It 'reports disabled and pending Web restart states without querying a supervisor' {
        Mock Test-Authorized { $true }
        Mock Get-Setting { $false } -ParameterFilter { $Name -eq 'AllowRemoteRestart' }
        (Get-WebRestartReadiness -Arguments @{ actor = 100 }).data.state | Should -Be 'disabled'
        $script:RestartRequested = $true
        (Get-WebRestartReadiness -Arguments @{ actor = 100 }).data.state | Should -Be 'already-requested'
        Should -Invoke Get-BridgeSupervisor -Times 0 -Exactly
    }

    It 'labels a reconstructable Web relaunch command without returning it' {
        Mock Test-Authorized { $true }
        Mock Get-BridgeSupervisor { @{ Name = 'pwsh.exe'; Supervised = $false } }
        Mock Get-BridgeRelaunchCommand { $null }
        (Get-WebRestartReadiness -Arguments @{ actor = 100 }).data.state | Should -Be 'unavailable'
        Mock Get-BridgeRelaunchCommand { @{ FilePath = 'C:/private/exec.exe'; Arguments = @('fixture-secret') } }
        $probe = Get-WebRestartReadiness -Arguments @{ actor = 100 }
        $probe.data.state | Should -Be 'relaunch-command-available'
        $probe | ConvertTo-Json -Depth 5 | Should -Not -Match 'private|fixture-secret|pwsh'
        $script:RestartRequested | Should -BeFalse
    }

    It 'only identifies processes running this exact bridge script' {
        $scriptPath = [IO.Path]::GetFullPath($script:BridgeLaunch.ScriptPath)
        Mock Get-CimInstance {
            @(
                [pscustomobject]@{ ProcessId = 4101; CreationDate = 'now'; CommandLine = "pwsh -File `"$scriptPath`" -ConfigPath config.json" }
                [pscustomobject]@{ ProcessId = 4102; CreationDate = 'now'; CommandLine = 'pwsh -File C:\OtherStation\TelegramBridge.ps1 -ConfigPath config.json' }
            )
        }

        $processMatches = @(Get-OtherBridgeProcess)
        @($processMatches).Count | Should -Be 1
        $processMatches[0].ProcessId | Should -Be 4101
    }

    It 'refuses while the setting is off, whatever supervises the process' {
        Mock Get-Setting { $false } -ParameterFilter { $Name -eq 'AllowRemoteRestart' }

        Request-BridgeRestart -ChatId 100 -UserId 100 | Should -BeFalse
        $script:RestartRequested | Should -BeFalse
    }

    It 'refuses when nothing would bring the bridge back' {
        # Exiting unsupervised with no way to relaunch is not a restart, it is
        # an outage with no way back in through the bot that just stopped.
        Mock Get-BridgeSupervisor { [pscustomobject]@{ Name = 'explorer.exe'; Supervised = $false } }
        Mock Get-BridgeRelaunchCommand { $null }

        Request-BridgeRestart -ChatId 100 -UserId 100 | Should -BeFalse
        Should -Invoke Send-TelegramMessage -Times 1 -Exactly -ParameterFilter { $Text -match 'explorer.exe' }
    }

    It 'restarts itself when started from a terminal, rather than refusing' {
        # How this is actually run during a shift: by hand from the VS Code
        # console, where no service exists to bring it back. Refusing there
        # left the only restart route as walking over to the playout machine.
        Mock Get-BridgeSupervisor { [pscustomobject]@{ Name = 'pwsh.exe'; Supervised = $false } }
        Mock Get-BridgeRelaunchCommand { [pscustomobject]@{ FilePath = 'pwsh.exe'; Arguments = @(); WorkingDirectory = '.' } }

        Request-BridgeRestart -ChatId 100 -UserId 100 | Should -BeTrue
        Should -Invoke Send-TelegramMessage -Times 1 -Exactly -ParameterFilter { $Text -match 'الجسر نفسه' }
    }

    It 'leaves the relaunch to the supervisor when there is one' {
        # Two bridges long-polling one bot token means button presses vanish
        # into whichever instance happened to receive them.
        Confirm-BridgeRestart -ChatId 100 -UserId 100 | Should -BeTrue

        $script:RestartRequested | Should -BeTrue
        $script:RestartSelfRelaunch | Should -BeFalse
    }

    It 'takes the relaunch on itself when nothing else will' {
        Mock Get-BridgeSupervisor { [pscustomobject]@{ Name = 'pwsh.exe'; Supervised = $false } }

        Confirm-BridgeRestart -ChatId 100 -UserId 100 | Should -BeTrue

        $script:RestartSelfRelaunch | Should -BeTrue
    }

    It 'quotes a launch path that contains a space' {
        # Start-Process -ArgumentList joins with spaces and quotes nothing, so
        # an unquoted "D:\cingy cg\..." reaches the replacement as
        # "-File D:\cingy" and the restart dies before it starts.
        $script:BridgeLaunch = @{
            ScriptPath             = $PSCommandPath
            ConfigPath             = 'D:\cingy cg\config.json'
            RuntimePath            = ''
            AllowMultipleInstances = $false
            RequireSingleInstance  = $true
            WorkingDirectory       = 'D:\cingy cg'
        }

        $command = Get-BridgeRelaunchCommand

        $command | Should -Not -BeNullOrEmpty
        $command.Arguments | Should -Contain '"D:\cingy cg\config.json"'
        $command.Arguments | Should -Contain '-RequireSingleInstance'
    }

    It 'asks before restarting rather than acting on the first tap' {
        Request-BridgeRestart -ChatId 100 -UserId 100 | Should -BeTrue
        $script:RestartRequested | Should -BeFalse
    }

    It 'warns that scenes are on air when confirming' {
        $script:OnAir[7] = @{ Key = 'Urgent'; At = (Get-Date); UserId = 42; Source = 'bridge' }

        Request-BridgeRestart -ChatId 100 -UserId 100 | Out-Null

        Should -Invoke Send-TelegramMessage -Times 1 -Exactly -ParameterFilter { $Text -match 'على الهواء' }
    }

    It 'signals the loop rather than killing the process from a callback' {
        # The finally block stops the relay, saves counters and releases the
        # single-instance mutex; exiting here would skip all of it and the
        # replacement would find the mutex still held.
        Confirm-BridgeRestart -ChatId 100 -UserId 100 | Should -BeTrue
        $script:RestartRequested | Should -BeTrue
    }

    It 'ignores a confirmation from a non-administrator' {
        Mock Test-Admin { $false }

        Confirm-BridgeRestart -ChatId 200 -UserId 200 | Should -BeFalse
        $script:RestartRequested | Should -BeFalse
    }

    It 'hides the button entirely while the setting is off' {
        Mock Get-Setting { $false } -ParameterFilter { $Name -eq 'AllowRemoteRestart' }
        Mock Get-Setting { $false } -ParameterFilter { $Name -eq 'EnableLiveRelay' }
        Mock Get-Setting { $false } -ParameterFilter { $Name -eq 'EnableRawCommand' }

        $flat = @((Get-AdminToolsCategoryKeyboard -Category 'system' -ChatId 100 -UserId 100).inline_keyboard |
                ForEach-Object { @($_) | ForEach-Object { $_['callback_data'] } })

        $flat | Should -Not -Contain 'menu:restart'
    }
}

Describe 'Operational numbers and status sharing' {
    BeforeEach {
        $script:OnAir = @{}
        $script:BridgeStartedAt = (Get-Date).AddHours(-26)
        $script:TelegramRateLimitHits = 7
        $script:AirOperationCounters = @{ Success = 12; Failed = 1; Blocked = 2 }
    }
    AfterAll { $script:OnAir = @{} }

    It 'reports uptime, which is what tells an administrator it has been restarting' {
        $text = ConvertFrom-TelegramHtmlText (Get-BridgeStatsText)
        # Columns are aligned in a <pre> table now, so label and value are
        # separated by padding rather than a colon.
        $text | Should -Match 'مدة التشغيل — 1 ي'
        $text | Should -Match ([regex]::Escape($script:BridgeVersion))
    }

    It 'separates flood limits from ordinary failures' {
        ConvertFrom-TelegramHtmlText (Get-BridgeStatsText) | Should -Match '\(429\) — 7'
    }

    It 'counts every air operation outcome' {
        $text = ConvertFrom-TelegramHtmlText (Get-BridgeStatsText)
        $text | Should -Match 'عمليات الهواء — 15'
    }

    It 'shares a plain summary that survives being pasted elsewhere' {
        $script:OnAir[3] = @{ Key = 'lower-third'; At = (Get-Date).AddMinutes(-4); UserId = 42; Source = 'bridge' }
        $text = Get-OnAirShareText
        $text | Should -Match 'طبقة 3: lower-third'
        $text | Should -Match 'منذ'
        # No inline-keyboard chrome, no callback data - it is meant to be copied.
        $text | Should -Not -Match 'callback_data'
    }

    It 'says plainly when nothing is on air rather than sharing an empty list' {
        Get-OnAirShareText | Should -Match 'لا شيء على الهواء'
    }
}

Describe 'Cancel reasons' {
    BeforeEach {
        $script:CancelReasons = @{}
        Mock Write-BridgeLog {}
        Mock Add-AuditEntry {}
        Mock Save-CancelReasons { $true }
    }
    AfterAll { $script:CancelReasons = @{} }

    It 'counts each reason separately' {
        Add-CancelReason -Reason 'template' -UserId 42 -Key 'alpha'
        Add-CancelReason -Reason 'template' -UserId 42 -Key 'beta'
        Add-CancelReason -Reason 'timing' -UserId 42 -Key 'alpha'

        $script:CancelReasons['template'] | Should -Be 2
        $script:CancelReasons['timing'] | Should -Be 1
    }

    It 'stores counts only, never field text or user ids' {
        # It must not become a second audit log.
        Add-CancelReason -Reason 'director' -UserId 7275359265 -Key 'الانتخابات'
        ($script:CancelReasons.Values | ForEach-Object { $_ }) | ForEach-Object { $_ | Should -BeOfType [int] }
        ($script:CancelReasons.Keys -join ' ') | Should -Not -Match '7275359265'
    }

    It 'labels every reason in Arabic for the digest' {
        foreach ($code in @('template', 'timing', 'director', 'other')) {
            Get-CancelReasonLabel -Reason $code | Should -Not -Be $code
        }
    }

    It 'offers a skip, because an unexplained undo is still a valid undo' {
        $flat = @((Get-CancelReasonKeyboard).inline_keyboard | ForEach-Object { @($_) | ForEach-Object { $_['callback_data'] } })
        $flat | Should -Contain 'menu'
        $flat | Should -Contain 'cancelreason:template'
    }

    It 'reports the breakdown in the usage digest' {
        $script:UsageCounts = @{ 'alpha' = 1 }
        $script:AirOperationCounters = @{ Success = 1; Failed = 0; Blocked = 0 }
        $script:CancelReasons = @{ 'template' = 3 }

        ConvertFrom-TelegramHtmlText (Get-UsageDigestText) | Should -Match 'قالب خاطئ — 3'
    }
}

Describe 'Missed events and template history' {
    BeforeEach {
        $script:OnAir = @{}
        $script:auditFile = Join-Path $TestDrive "audit-$([guid]::NewGuid().ToString('N')).jsonl"
        $recent = (Get-Date).ToUniversalTime().AddMinutes(-30).ToString('o')
        $old = (Get-Date).ToUniversalTime().AddDays(-3).ToString('o')
        Set-Content -LiteralPath $script:auditFile -Encoding utf8 -Value @(
            (@{ timestampUtc = $recent; action = 'SHOW'; result = 'success'; userId = 42; layer = 3; target = 'الانتخابات'; message = '' } | ConvertTo-Json -Compress)
            (@{ timestampUtc = $recent; action = 'HIDE'; result = 'success'; userId = 42; layer = 3; target = ''; message = '' } | ConvertTo-Json -Compress)
            (@{ timestampUtc = $recent; action = 'SHOW'; result = 'failed'; userId = 42; layer = 4; target = 'الطقس'; message = 'engine refused' } | ConvertTo-Json -Compress)
            (@{ timestampUtc = $old; action = 'SHOW'; result = 'success'; userId = 99; layer = 3; target = 'قديم-جدًا'; message = '' } | ConvertTo-Json -Compress)
        )
        Mock Get-UserDisplayName { 'أحمد' }
    }
    AfterAll { $script:OnAir = @{} }

    It 'summarises what happened while nobody was looking' {
        # The digest is HTML now; read it the way the operator sees it.
        $text = ConvertFrom-TelegramHtmlText (Get-MissedEventsText -Hours 12)
        # Grouped by graphic, not by verb: which template moved is the
        # question at a handover, and who moved it.
        $text | Should -Match 'الانتخابات'
        $text | Should -Match 'أحمد'
        $text | Should -Match 'إخفاء وخروج: 1'
    }

    It 'calls out failures, which is the part worth reading' {
        # The digest is HTML now; read it the way the operator sees it.
        $text = ConvertFrom-TelegramHtmlText (Get-MissedEventsText -Hours 12)
        $text | Should -Match 'فشل: 1'
        $text | Should -Match 'engine refused'
    }

    It 'ignores anything outside the window' {
        # The three-day-old entry names a template the recent ones do not.
        (ConvertFrom-TelegramHtmlText (Get-MissedEventsText -Hours 12)) | Should -Not -Match 'قديم-جدًا'
    }

    It 'splits a shared graphic between the operators who ran it' {
        # The question at a handover is not "20 times" but "by whom": one busy
        # operator and four colliding on the same layer read identically
        # without the breakdown.
        $recent = (Get-Date).ToUniversalTime().AddMinutes(-20).ToString('o')
        $rows = foreach ($n in 1..2) {
            @{ timestampUtc = $recent; action = 'SHOW'; result = 'success'; userId = 42; layer = 3; target = 'عاجل'; message = '' } | ConvertTo-Json -Compress
        }
        $rows += foreach ($n in 1..3) {
            @{ timestampUtc = $recent; action = 'SHOW'; result = 'success'; userId = 77; layer = 3; target = 'عاجل'; message = '' } | ConvertTo-Json -Compress
        }
        Add-Content -LiteralPath $script:auditFile -Encoding utf8 -Value $rows
        Mock Get-UserDisplayName { if ($UserId -eq 77) { 'محمد' } else { 'أحمد' } }

        # The digest is HTML now; read it the way the operator sees it.
        $text = ConvertFrom-TelegramHtmlText (Get-MissedEventsText -Hours 12)

        $text | Should -Match 'محمد 3'
        $text | Should -Match 'أحمد 2'
        $text | Should -Match 'مشغّلين'
    }

    It 'names one operator inline rather than tallying a single person' {
        # The digest is HTML now; read it the way the operator sees it.
        $text = ConvertFrom-TelegramHtmlText (Get-MissedEventsText -Hours 12)

        $text | Should -Match 'الانتخابات .* أحمد'
        $text | Should -Not -Match 'أحمد 1'
    }

    It 'reports the total number of shows, not just the top graphics' {
        (ConvertFrom-TelegramHtmlText (Get-MissedEventsText -Hours 12)) | Should -Match 'ما عُرض — 2 عرضًا'
    }

    It 'passes activity notes through verbatim rather than counting them' {
        # The old digest bucketed every message-only record as "other", which
        # was both the largest number on screen and the least informative.
        Add-Content -LiteralPath $script:auditFile -Encoding utf8 -Value (
            @{ timestampUtc = (Get-Date).ToUniversalTime().AddMinutes(-10).ToString('o')
                event        = 'activity'; message = '📰 نشر شريط الأخبار بواسطة أحمد: 39 خبرًا'
            } | ConvertTo-Json -Compress)

        ConvertFrom-TelegramHtmlText (Get-MissedEventsText -Hours 12) | Should -Match '39 خبرًا'
    }
    It 'says so plainly when nothing happened' {
        Set-Content -LiteralPath $script:auditFile -Value '' -Encoding utf8
        ConvertFrom-TelegramHtmlText (Get-MissedEventsText -Hours 12) | Should -Match 'لا شيء مسجّل'
    }

    It 'escapes a template name and sends the digest as HTML' {
        # The digest carries template names, operator names and free-text audit
        # messages - a single '<' in any of them would cost the whole screen a
        # 400, which reads on the phone as the button doing nothing.
        Mock Get-MissedEventsRecords {
            @([pscustomobject]@{ Action = 'SHOW'; Target = '<b>عاجل'; UserId = 7; When = (Get-Date); Result = 'ok'; Message = '' })
        }

        $raw = Get-MissedEventsText -Hours 12
        $raw | Should -Match '&lt;b&gt;عاجل'
        $raw | Should -Match '<blockquote>'
        ConvertFrom-TelegramHtmlText $raw | Should -Match '<b>عاجل'
    }

    It 'answers who used a template, across the whole retained history' {
        $text = Get-TemplateHistoryText -Query 'الانتخابات'
        $text | Should -Match 'أحمد'
        $text | Should -Match 'SHOW'
    }

    It 'reports honestly when a template has no recorded use' {
        Get-TemplateHistoryText -Query 'لا-يوجد' | Should -Match 'لا يوجد سجل'
    }

    It 'asks for a name instead of dumping everything' {
        Get-TemplateHistoryText -Query '   ' | Should -Match 'اكتب اسم القالب'
    }
}

Describe 'The audit trail is archived, never dropped' {
    BeforeAll { $script:OriginalAuditFile = $script:auditFile }
    # Restored, because $script: here is the same scope the loaded bridge uses:
    # leaving it pointed at a TestDrive path silently broke every later suite
    # that reads the audit trail.
    AfterAll { $script:auditFile = $script:OriginalAuditFile }

    BeforeEach {
        Mock Write-BridgeLog {}
        # A directory per test, so one test's archives are never another's.
        $script:auditFile = Join-Path (New-Item -ItemType Directory -Path (Join-Path $TestDrive ([guid]::NewGuid().ToString('N')))).FullName 'audit.jsonl'
        Mock Get-SettingInt { 0 } -ParameterFilter { $Name -eq 'AuditMaxSizeMB' }
        Mock Get-SettingInt { 0 } -ParameterFilter { $Name -eq 'AuditArchiveKeepFiles' }
    }
    AfterEach { $script:auditFile = $script:OriginalAuditFile }

    It 'leaves the file alone below the limit, and when rotation is off' {
        Set-Content -LiteralPath $script:auditFile -Value '{"message":"صغير"}' -Encoding utf8

        Invoke-AuditRotation | Should -BeFalse
        Test-Path -LiteralPath $script:auditFile | Should -BeTrue
    }

    It 'archives past the limit instead of deleting anything' {
        # bridge.log drops its oldest generation, which is right for a
        # diagnostic log and wrong for the record of who put what on air.
        Mock Get-SettingInt { 1 } -ParameterFilter { $Name -eq 'AuditMaxSizeMB' }
        Set-Content -LiteralPath $script:auditFile -Value ('x' * 1200000) -Encoding utf8

        Invoke-AuditRotation | Should -BeTrue

        Test-Path -LiteralPath $script:auditFile | Should -BeFalse
        @(Get-AuditArchiveFiles) | Should -HaveCount 1
    }

    It 'still finds the history through the archive after a rotation' {
        # The first digest after a rotation must not report an empty morning.
        $dir = Split-Path -Parent $script:auditFile
        $old = '{"timestampUtc":"' + (Get-Date).ToUniversalTime().AddMinutes(-10).ToString('o') + '","message":"حدث قديم"}'
        Set-Content -LiteralPath (Join-Path $dir 'audit-20260101-000000.jsonl') -Value $old -Encoding utf8
        $new = '{"timestampUtc":"' + (Get-Date).ToUniversalTime().ToString('o') + '","message":"حدث جديد"}'
        Set-Content -LiteralPath $script:auditFile -Value $new -Encoding utf8

        $records = @(Read-AuditRecords -MaxLines 500)

        @($records | ForEach-Object { $_.message }) | Should -Contain 'حدث قديم'
        @($records | ForEach-Object { $_.message }) | Should -Contain 'حدث جديد'
    }

    It 'prunes only when explicitly told to keep a fixed number' {
        Mock Get-SettingInt { 1 } -ParameterFilter { $Name -eq 'AuditMaxSizeMB' }
        Mock Get-SettingInt { 1 } -ParameterFilter { $Name -eq 'AuditArchiveKeepFiles' }
        $dir = Split-Path -Parent $script:auditFile
        Set-Content -LiteralPath (Join-Path $dir 'audit-20260101-000000.jsonl') -Value 'قديم' -Encoding utf8
        Set-Content -LiteralPath $script:auditFile -Value ('x' * 1200000) -Encoding utf8

        Invoke-AuditRotation | Should -BeTrue

        @(Get-AuditArchiveFiles) | Should -HaveCount 1
    }
}

Describe 'Version 6 administrator health center' {
    BeforeEach {
        $script:RuntimeState = New-BridgeRuntimeState
        $script:RuntimeState.Monitoring.TelegramConnectionState = 'connected'
        $script:RuntimeState.Monitoring.CinegyHealthState = 'healthy'
        $script:OutputMonitorFailureCount = 0
        $script:OutputMonitorFailureAlerted = $false
        $script:OutputBlackAlerted = $false
        $script:ScheduleEvents = @()
    }

    It 'summarizes every operational component without running a new probe' {
        $snapshot = [pscustomobject]@{ DiskFreeGB = 10; RuntimeStorageBytes = 0L; BackupStorageBytes = 0L }

        # The health centre is HTML now; read it as the operator sees it.
        $text = ConvertFrom-TelegramHtmlText (Get-BridgeHealthCenterText -DiagnosticsSnapshot $snapshot -Warnings @())

        # Each row now carries an identity glyph beside its state colour: a
        # column of seven 🟢 says nothing about which row is which.
        # A three-column table row: state, identity, name.
        $text | Should -Match '🟢\s+📡\s+Telegram'
        $text | Should -Match '🟢\s+🎛\s+Cinegy'
        $text | Should -Match 'مراقبة المخرج'
        $text | Should -Match 'البث المرحّل'
        $text | Should -Match 'التخزين'
        $text | Should -Match 'الجدولة'
    }

    It 'marks disconnected Telegram and unhealthy Cinegy as red' {
        $script:RuntimeState.Monitoring.TelegramConnectionState = 'disconnected'
        $script:RuntimeState.Monitoring.CinegyHealthState = 'unhealthy'
        $snapshot = [pscustomobject]@{ DiskFreeGB = 10; RuntimeStorageBytes = 0L; BackupStorageBytes = 0L }

        # The health centre is HTML now; read it as the operator sees it.
        $text = ConvertFrom-TelegramHtmlText (Get-BridgeHealthCenterText -DiagnosticsSnapshot $snapshot -Warnings @())

        $text | Should -Match '🔴\s+📡\s+Telegram'
        $text | Should -Match '🔴\s+🎛\s+Cinegy'
    }

    It 'offers refresh full status diagnostics and return controls' {
        $callbacks = @((Get-HealthCenterKeyboard).inline_keyboard | ForEach-Object { @($_) } | ForEach-Object callback_data)

        $callbacks | Should -Contain 'menu:healthcenter'
        $callbacks | Should -Contain 'menu:fullstatus'
        $callbacks | Should -Contain 'menu:diagnostics'
        $callbacks | Should -Contain 'menu:admintools'
    }

    Context 'administrator navigation' {
        BeforeEach {
            Mock Confirm-TelegramCallback {}
            Mock Test-TelegramPrivateChat { $true }
            Mock Test-Authorized { $true }
            Mock Update-UserLastActivity {}
            Mock Invoke-HealthCenterCommand {}
        }

        It 'shows the health center in administrator tools' {
            Mock Get-RunningRelayProcess { $null }
            $callbacks = @((Get-AdminToolsCategoryKeyboard -Category 'health' -ChatId 100 -UserId 101).inline_keyboard | ForEach-Object { @($_) } | ForEach-Object callback_data)

            $callbacks | Should -Contain 'menu:healthcenter'
        }

        It 'reaches the menu in one tap from every tools category' {
            Mock Get-RunningRelayProcess { $null }
            foreach ($category in 'users', 'content', 'health', 'system') {
                $last = @((Get-AdminToolsCategoryKeyboard -Category $category -ChatId 100 -UserId 101).inline_keyboard)[-1]
                @($last | ForEach-Object callback_data) | Should -Contain 'menu:main' -Because "the $category tools are two levels down, and the live controls are on the menu"
            }
        }

        It 'labels every way home the same' {
            # Two labels for one destination read as two destinations.
            $homeLabel = (T 'common.home')
            $buttons = foreach ($keyboard in (Get-AdminToolsKeyboard), (Get-ApprovalKeyboard -TargetChatId 5)) {
                foreach ($row in $keyboard.inline_keyboard) { @($row) | Where-Object { $_.callback_data -in 'menu', 'menu:main' } }
            }
            $buttons = @($buttons)
            $buttons.Count | Should -Be 2
            $buttons | ForEach-Object { $_.text | Should -Be $homeLabel }
        }

        It 'routes the health center callback only after the admin guard succeeds' {
            Mock Test-CallbackAdmin { $true }
            $callback = [pscustomobject]@{
                id = 'health-center-admin'
                from = [pscustomobject]@{ id = 101 }
                message = [pscustomobject]@{ chat = [pscustomobject]@{ id = 100; type = 'private' } }
                data = 'menu:healthcenter'
            }

            Invoke-CallbackQuery -CallbackQuery $callback

            Should -Invoke Invoke-HealthCenterCommand -Times 1 -Exactly -ParameterFilter { $ChatId -eq 100 -and $UserId -eq 101 }
        }

        It 'rejects a forged health center callback from an operator' {
            Mock Test-CallbackAdmin { $false }
            $callback = [pscustomobject]@{
                id = 'health-center-operator'
                from = [pscustomobject]@{ id = 101 }
                message = [pscustomobject]@{ chat = [pscustomobject]@{ id = 100; type = 'private' } }
                data = 'menu:healthcenter'
            }

            Invoke-CallbackQuery -CallbackQuery $callback

            Should -Invoke Invoke-HealthCenterCommand -Times 0 -Exactly
        }
    }
}

Describe 'Version 6 bounded administrator catalogues' {
    It 'keeps one thousand templates below the Telegram button limit with absolute indexes' {
        $map = @{}
        $order = @(0..999 | ForEach-Object {
                $key = 'template-{0:d4}' -f $_
                $map[$key] = [pscustomobject]@{ Key = $key; Layer = ($_ % 20) + 1 }
                $key
            })
        Mock Get-TemplateStore { [pscustomobject]@{ Map = $map; Order = $order; Errors = @() } }

        $keyboard = Get-TemplateAdminCatalogueKeyboard -Page 1 -PageSize 20
        $buttons = @($keyboard.inline_keyboard | ForEach-Object { @($_) })
        $callbacks = @($buttons.callback_data)

        $buttons.Count | Should -BeLessThan 100
        $callbacks | Should -Contain 'tadm:20'
        $callbacks | Should -Contain 'tadmpage:0'
        $callbacks | Should -Contain 'tadmpage:2'
    }

    It 'keeps two hundred and fifty users bounded with absolute user ids' {
        $users = @(0..249 | ForEach-Object {
                [pscustomobject]@{ UserId = 1000 + $_; Alias = "User $_"; Role = 'operator'; Disabled = $false; LastActivityAt = $null }
            })
        Mock Get-AuthorizedUsers { $users }
        Mock Test-Owner { $false }

        $keyboard = Get-UsersAdminKeyboard -ViewerUserId 9999 -Page 1 -PageSize 10
        $buttons = @($keyboard.inline_keyboard | ForEach-Object { @($_) })
        $callbacks = @($buttons.callback_data)

        # One row per person now, so ten people are ten rows and not fifty:
        # ten names, three pager buttons and the way back.
        $buttons.Count | Should -BeLessOrEqual 14
        $callbacks | Should -Contain 'usr:card:1010:1'
        $callbacks | Should -Contain 'userspage:0'
        $callbacks | Should -Contain 'userspage:2'
        # And the actions live on that person's card, where a press cannot
        # land on somebody else.
        @((Get-UserCardKeyboard -TargetUserId 1010 -ViewerUserId 9999 -Page 1).inline_keyboard |
                ForEach-Object { @($_) } | ForEach-Object { $_['callback_data'] }) |
            Should -Contain 'usr:toggle:1010'
    }

    It 'keeps two hundred pending access requests bounded and sorted by id' {
        $script:PendingApprovals = @{}
        200..1 | ForEach-Object { $script:PendingApprovals[[long]$_] = @{ Name = "Request $_" } }

        $keyboard = Get-PendingKeyboard -Page 1 -PageSize 20
        $buttons = @($keyboard.inline_keyboard | ForEach-Object { @($_) })
        $callbacks = @($buttons.callback_data)

        $buttons.Count | Should -BeLessThan 100
        $callbacks | Should -Contain 'approve:21'
        $callbacks | Should -Contain 'pendingpage:0'
        $callbacks | Should -Contain 'pendingpage:2'
    }

    Context 'page callback routing' {
        BeforeEach {
            Mock Confirm-TelegramCallback {}
            Mock Test-TelegramPrivateChat { $true }
            Mock Test-Authorized { $true }
            Mock Update-UserLastActivity {}
            Mock Test-CallbackAdmin { $true }
            Mock Test-CallbackTemplateReminderManager { $true }
            Mock Send-TelegramMessage {}
            Mock Show-UsersAdminScreen {}
            Mock Get-TemplateAdminCatalogueKeyboard { @{ inline_keyboard = @() } }
            Mock Get-PendingKeyboard { @{ inline_keyboard = @() } }
        }

        It 'routes template user and pending page callbacks to their absolute page' {
            foreach ($case in @(
                    @{ Data = 'tadmpage:4'; Id = 'template-page' }
                    @{ Data = 'userspage:3'; Id = 'users-page' }
                    @{ Data = 'pendingpage:2'; Id = 'pending-page' }
                )) {
                $callback = [pscustomobject]@{
                    id = $case.Id
                    from = [pscustomobject]@{ id = 101 }
                    message = [pscustomobject]@{ chat = [pscustomobject]@{ id = 100; type = 'private' } }
                    data = $case.Data
                }
                Invoke-CallbackQuery -CallbackQuery $callback
            }

            Should -Invoke Get-TemplateAdminCatalogueKeyboard -Times 1 -Exactly -ParameterFilter { $Page -eq 4 }
            Should -Invoke Show-UsersAdminScreen -Times 1 -Exactly -ParameterFilter { $Page -eq 3 }
            Should -Invoke Get-PendingKeyboard -Times 1 -Exactly -ParameterFilter { $Page -eq 2 }
        }
    }
}

Describe 'Operation reference lookup' {
    BeforeAll {
        $script:RefLog = Join-Path $TestDrive 'ref-bridge.log'
        @(
            '2026-08-31 21:40:01 [WARN] AIR_OP id=air-5023333b032c476eb48204ca08032a98 action=SHOW result=blocked user=10 layer=7'
            '2026-08-31 21:40:02 [INFO] Some unrelated line mentioning 5023333b in passing'
            '2026-08-31 21:41:00 [INFO] AIR_OP id=air-8a07c90f7f7145fc9222a681f8c58699 action=HIDE result=ok user=10 layer=4'
        ) | Set-Content -LiteralPath $script:RefLog -Encoding utf8
    }

    It 'returns the operation record for a reference' {
        $lines = Find-OperationByReference -Reference '5023333b' -Path $script:RefLog

        @($lines).Count | Should -Be 1
        @($lines)[0] | Should -Match 'result=blocked'
    }

    It 'ignores a line that merely mentions the reference' {
        # This is a lookup, not a log search: only structured AIR_OP records
        # come back, or the screen becomes a way to read the least redacted
        # file the bridge writes, a keyword at a time.
        $lines = Find-OperationByReference -Reference '5023333b' -Path $script:RefLog

        @($lines | Where-Object { $_ -match 'unrelated' }).Count | Should -Be 0
    }

    It 'refuses anything that is not eight hex characters' {
        foreach ($bad in 'AIR_OP', 'result=ok', '502333', '5023333bb', 'zzzzzzzz', '') {
            Find-OperationByReference -Reference $bad -Path $script:RefLog | Should -BeNullOrEmpty
        }
    }

    It 'accepts the reference in either case, as it is pasted' {
        @(Find-OperationByReference -Reference '5023333B' -Path $script:RefLog).Count | Should -Be 1
    }

    It 'returns nothing rather than throwing when the log has rotated away' {
        @(Find-OperationByReference -Reference '5023333b' -Path (Join-Path $TestDrive 'gone.log')).Count | Should -Be 0
    }

    It 'offers the lookup from the diagnostics screen' {
        $callbacks = @((Get-DiagnosticsKeyboard).inline_keyboard | ForEach-Object { @($_) } | ForEach-Object { $_['callback_data'] })

        $callbacks | Should -Contain 'diag:findref'
    }

    It 'refuses a non-administrator who reaches the prompt anyway' {
        Mock Test-Admin { $false }
        Mock Send-TelegramMessage { }
        Set-PendingState -ChatId 555 -State @{ Mode = 'operation_reference'; UserId = 555 }

        Complete-OperationReferenceLookup -ChatId 555 -UserId 555 -Value '5023333b'

        Should -Invoke Send-TelegramMessage -Times 1 -Exactly -ParameterFilter { $Text -match 'للمشرف وحده' }
    }
}

Describe 'Reference lookup with exactly one hit' {
    BeforeEach {
        Mock Test-Admin { $true }
        Mock Send-TelegramPagedText { }
        Mock Send-TelegramMessage { }
    }

    It 'reports a single match instead of throwing on it' {
        # PowerShell unwraps a one-item array on return, so a lookup that hit
        # exactly one AIR_OP line came back as a [string] - and .Count on a
        # string throws under StrictMode. It reached production as
        # "Unhandled error processing message ... property 'Count' cannot be
        # found", which is the one shape a lookup is most likely to have.
        Mock Find-OperationByReference { 'AIR_OP id=air-5023333b032c476eb48204ca08032a98 action=SHOW result=blocked' }
        Set-PendingState -ChatId 777 -State @{ Mode = 'operation_reference'; UserId = 777 }

        { Complete-OperationReferenceLookup -ChatId 777 -UserId 777 -Value '5023333b' } | Should -Not -Throw

        Should -Invoke Send-TelegramPagedText -Times 1 -Exactly -ParameterFilter { $Text -match '1 سطرًا' -and $Text -match 'result=blocked' }
    }

    It 'says the log has nothing rather than counting an empty result wrong' {
        Mock Find-OperationByReference { @() }
        Set-PendingState -ChatId 777 -State @{ Mode = 'operation_reference'; UserId = 777 }

        Complete-OperationReferenceLookup -ChatId 777 -UserId 777 -Value '5023333b'

        Should -Invoke Send-TelegramPagedText -Times 1 -Exactly -ParameterFilter { $Text -match 'لا سجل' }
    }

    It 'tells a bad reference apart from a log that simply has no such line' {
        # One function could not report both: an empty array comes back from
        # PowerShell as $null, exactly as an absent value does, so a rotated
        # log read as a malformed reference. The shape check is its own now.
        Set-PendingState -ChatId 777 -State @{ Mode = 'operation_reference'; UserId = 777 }

        Complete-OperationReferenceLookup -ChatId 777 -UserId 777 -Value 'AIR_OP'

        Should -Invoke Send-TelegramMessage -Times 1 -Exactly -ParameterFilter { $Text -match 'ليس مرجعًا' }
    }

    It 'accepts the shape without touching the log' {
        Test-OperationReference -Reference '5023333B' | Should -BeTrue
        Test-OperationReference -Reference 'AIR_OP' | Should -BeFalse
        Test-OperationReference -Reference '' | Should -BeFalse
    }
}

Describe 'The health screen can be read down its state column' {
    BeforeEach {
        Mock Get-BridgeUsageMetrics { @{ OperationsToday = 3; ActiveOperators = 1; OnAirCount = 0 } }
        Mock Get-UpcomingScheduleEvents { @() }
        Mock Get-BridgeDiagnosticsSnapshot { @{ DiskFreeGB = 40 } }
    }

    It 'gives every subsystem a row, with the glyph in a column of its own' {
        # Eight sentences each starting with a coloured circle is parsed one
        # line at a time; a column of them is scanned in one movement, which
        # is the whole job of this screen.
        $table = @(@(Get-BridgeHealthCenterBlocks -Warnings @()) | Where-Object { $_.type -eq 'table' })[0]

        @($table.cells[0]).Count | Should -Be 3
        @($table.cells).Count | Should -Be 9
        foreach ($row in @($table.cells | Select-Object -Skip 1)) {
            @($row)[1].text | Should -BeIn @('🟢', '🟠', '🔴')
        }
    }

    It 'puts a fault above the healthy rows, not in row six' {
        $script:RuntimeState.Monitoring.CinegyHealthState = 'unhealthy'
        try {
            $table = @(@(Get-BridgeHealthCenterBlocks -Warnings @()) | Where-Object { $_.type -eq 'table' })[0]
            $first = @($table.cells)[1]

            @($first)[0].text | Should -Be 'Cinegy'
            @($first)[1].text | Should -Be '🔴'
        }
        finally { $script:RuntimeState.Monitoring.CinegyHealthState = 'unknown' }
    }

    It 'builds the lines from the same rows, so the two screens cannot disagree' {
        $rows = @(Get-BridgeHealthRows -DiagnosticsSnapshot @{ DiskFreeGB = 40 } -Warnings @())
        # The health centre is HTML now; read it as the operator sees it.
        $text = ConvertFrom-TelegramHtmlText (Get-BridgeHealthCenterText -DiagnosticsSnapshot @{ DiskFreeGB = 40 } -Warnings @())

        foreach ($row in $rows) {
            # Icon, identity glyph, name, detail - the shape the screen renders
            # every row in, so the two still cannot drift apart.
            # The exact shape the screen renders every row in, so the two
            # still cannot drift apart: state, identity, name — detail.
            $text | Should -Match ([regex]::Escape("$($row.Icon) $($row.Glyph) $($row.Name) — $($row.Detail)"))
        }
    }
}

Describe 'The status screens lead with the verdict and table what is on air' {
    BeforeEach {
        Mock Get-AuditOperatorName { 'سامي' }
        $script:OnAir.Clear()
    }
    AfterEach { $script:OnAir.Clear() }

    It 'says the screen is empty rather than drawing a table of nothing' {
        $blocks = @(Get-OnAirTableBlocks)

        @($blocks | Where-Object { $_.type -eq 'table' }).Count | Should -Be 0
        $blocks[0].text | Should -Match 'لا شيء على الهواء'
    }

    It 'gives each live layer a row, four columns wide like every other table' {
        $script:OnAir[7] = @{ Key = 'urgent'; At = (Get-Date).AddMinutes(-5); UserId = 10 }
        $script:OnAir[8] = @{ Key = 'ticker'; At = (Get-Date).AddSeconds(-2); UserId = 10 }

        $table = @(@(Get-OnAirTableBlocks) | Where-Object { $_.type -eq 'table' })[0]

        @($table.cells).Count | Should -Be 3
        @($table.cells[0]).Count | Should -Be 4
        @($table.cells[1])[1].text | Should -Be 'urgent'
        # A layer that went up two seconds ago reads better than "منذ 0 ثانية".
        @($table.cells[2])[2].text | Should -Be 'الآن'
    }

    It 'puts the verdict above everything and folds nothing' {
        $blocks = @(Get-StatusRichBlocks -Title 'ℹ️ الحالة' -Overall '🟠 طبقات على الهواء' `
                -DetailLines @('🌐 127.0.0.1', '', '📶 حالة بيانات Cinegy: حديثة'))

        $blocks[0].type | Should -Be 'heading'
        $blocks[1].text | Should -Be '🟠 طبقات على الهواء'
        # The detail used to sit under one disclosure triangle. This screen is
        # read while something is wrong, and a screen that must be opened
        # before it can be read gets screenshotted half empty.
        @($blocks | Where-Object { $_.type -eq 'details' }).Count | Should -Be 0
        $texts = @($blocks | ForEach-Object { if ($_.ContainsKey('text')) { [string]$_.text } else { '' } })
        @($texts | Where-Object { $_ -eq '📶 حالة بيانات Cinegy: حديثة' }).Count | Should -Be 1
        # A blank line is a text-screen device; as a block it renders as a gap
        # that looks like something failed to load.
        @($blocks | Where-Object { $_.type -eq 'paragraph' -and [string]::IsNullOrWhiteSpace([string]$_.text) }).Count | Should -Be 0
    }

    It 'turns a bold-only line into a section heading with a rule above it' {
        $blocks = @(Get-StatusRichBlocks -Title '📊 الحالة الكاملة' -Overall '🟢 كل شيء سليم' `
                -DetailLines @('🌐 127.0.0.1', '', '<b>🩺 صحة الخدمات</b>', 'Telegram: سليم'))

        $head = @($blocks | Where-Object { $_.type -eq 'heading' -and $_.text -eq '🩺 صحة الخدمات' })
        @($head).Count | Should -Be 1
        $at = [array]::IndexOf($blocks, $head[0])
        $blocks[$at - 1].type | Should -Be 'divider'
    }

    It 'does not draw two rules in a row where a text separator met a heading' {
        # ℹ️ الحالة writes a box-drawing rule and then a bold heading. Rendered
        # literally that is a divider, a second divider, and nothing between
        # them - which reads as a section that failed to load.
        $blocks = @(Get-StatusRichBlocks -Title 'ℹ️ الحالة' -Overall '🟢 كل شيء سليم' `
                -DetailLines @('━━━━━━━━━━━━━━━━━', '<b>🔄 التزامن</b>', '✅ الحالة متزامنة مع Cinegy.'))

        for ($i = 1; $i -lt $blocks.Count; $i++) {
            if ($blocks[$i].type -eq 'divider') { $blocks[$i - 1].type | Should -Not -Be 'divider' }
        }
    }

    It 'lifts what the channel is playing above the layer table, once' {
        # It answers "is this the right moment for the strap", and it was
        # arriving folded - which is the same as not arriving.
        $material = '🎞 الآن: نشرة الأخبار · بعدها: تقرير'
        $blocks = @(Get-StatusRichBlocks -Title 'ℹ️ الحالة' -Overall '🟢 كل شيء سليم' `
                -Highlights @($material) -DetailLines @('🌐 127.0.0.1', $material))

        $texts = @($blocks | ForEach-Object { if ($_.ContainsKey('text')) { [string]$_.text } else { '' } })
        @($texts | Where-Object { $_ -eq $material }).Count | Should -Be 1
        [array]::IndexOf($texts, $material) | Should -BeLessThan ([array]::IndexOf(@($blocks.type), 'divider'))
    }

    It 'shows the identity and the clock in the header' {
        # The id is what an operator is asked for when requesting access or
        # reporting a fault; the clock says whether the screen is current.
        $identity = '👤 معرّفك: 8201739556'
        $blocks = @(Get-StatusRichBlocks -Title 'ℹ️ الحالة' -Overall '🟢 كل شيء سليم' `
                -Identity $identity -Clock '🕒 <code>2026-09-10 10:00:00</code> (محلي)' -DetailLines @('🌐 127.0.0.1'))

        $blocks[2].text | Should -Be $identity
        # The tags come off on the way in: the block renderer has no tag syntax
        # and would print them.
        $blocks[3].text | Should -Be '🕒 2026-09-10 10:00:00 (محلي)'
        $texts = @($blocks | ForEach-Object { if ($_.ContainsKey('text')) { [string]$_.text } else { '' } })
        @($texts | Where-Object { $_ -eq $identity }).Count | Should -Be 1
    }

    It 'omits the identity paragraph entirely when none is supplied' {
        $blocks = @(Get-StatusRichBlocks -Title 'ℹ️ الحالة' -Overall '🟢 كل شيء سليم' -DetailLines @())

        $blocks[2].type | Should -Be 'divider'
    }
}

Describe 'A log line is shown in the font it was written for' {
    BeforeEach {
        Mock Test-Admin { $true }
        Mock Send-TelegramPagedText { }
        Mock Send-TelegramMessage { }
    }

    It 'sends the matching lines as preformatted, so the columns stay columns' {
        # id=, action= and result= are held in place by spaces; a proportional
        # font stops them lining up between rows and the eye loses the column.
        Mock Find-OperationByReference { @('AIR_OP id=air-5023333b action=SHOW result=ok', 'AIR_OP id=air-5023333b action=HIDE result=ok') }
        Mock Send-TelegramRichMessage { $true }
        Set-PendingState -ChatId 777 -State @{ Mode = 'operation_reference'; UserId = 777 }

        Complete-OperationReferenceLookup -ChatId 777 -UserId 777 -Value '5023333b'

        Should -Invoke Send-TelegramRichMessage -Times 1 -Exactly -ParameterFilter {
            @($Blocks | Where-Object { $_.type -eq 'pre' }).Count -eq 1
        }
        Should -Invoke Send-TelegramPagedText -Times 0 -Exactly
    }

    It 'falls back to the text version when rich sending is refused' {
        Mock Find-OperationByReference { @('AIR_OP id=air-5023333b action=SHOW result=ok') }
        Mock Send-TelegramRichMessage { $false }
        Set-PendingState -ChatId 777 -State @{ Mode = 'operation_reference'; UserId = 777 }

        Complete-OperationReferenceLookup -ChatId 777 -UserId 777 -Value '5023333b'

        Should -Invoke Send-TelegramPagedText -Times 1 -Exactly
    }

    It 'does not draw an empty code block when the log has no such line' {
        Mock Find-OperationByReference { @() }
        Mock Send-TelegramRichMessage { $true }
        Set-PendingState -ChatId 777 -State @{ Mode = 'operation_reference'; UserId = 777 }

        Complete-OperationReferenceLookup -ChatId 777 -UserId 777 -Value '5023333b'

        Should -Invoke Send-TelegramRichMessage -Times 0 -Exactly
        Should -Invoke Send-TelegramPagedText -Times 1 -Exactly
    }
}

Describe 'The pending access requests screen' {
    BeforeEach { $script:PendingApprovals.Clear() }
    AfterAll { $script:PendingApprovals.Clear() }

    It 'shows who is asking, from which id, and since when' {
        $script:PendingApprovals[555001] = @{ Name = 'مشغّل جديد'; ChatId = 555001; UserId = 999777; RequestedAt = (Get-Date).AddMinutes(-30) }

        $text = Get-PendingApprovalsText

        $text | Should -Match 'مشغّل جديد'
        # The id is what the administrator is actually granting control to.
        $text | Should -Match '999777'
        $text | Should -Match 'منذ'
    }

    It 'escapes a name its requester chose' {
        # The only text on this screen written by a stranger.
        $script:PendingApprovals[555002] = @{ Name = '<b>مدير</b>'; ChatId = 555002; UserId = 555002; RequestedAt = (Get-Date) }

        $text = Get-PendingApprovalsText

        $text | Should -Match '&lt;b&gt;'
        $text | Should -Not -Match '<b>مدير'
    }

    It 'says there are none rather than showing an empty screen' {
        Get-PendingApprovalsText | Should -Match 'لا طلبات'
    }

    It 'colours approval and leaves the refusal plain' {
        $script:PendingApprovals[555003] = @{ Name = 'س'; ChatId = 555003; UserId = 555003; RequestedAt = (Get-Date) }
        $buttons = @((Get-PendingKeyboard).inline_keyboard | ForEach-Object { @($_) })
        $yes = @($buttons | Where-Object { [string]$_['callback_data'] -eq 'approve:555003' })[0]
        $no = @($buttons | Where-Object { [string]$_['callback_data'] -eq 'reject:555003' })[0]

        $yes['style'] | Should -Be 'success'
        $no.ContainsKey('style') | Should -BeFalse
    }
}

Describe 'The authorized users roster' {
    It 'shows the id, the role and the state for each person' {
        $text = Get-AuthorizedUsersText

        # The id is what ties a person to the log, to an operation reference
        # and to the access request that was approved.
        $text | Should -Match '<code>111111111</code>'
        $text | Should -Match 'مالك'
        $text | Should -Match 'مستخدم'
    }

    It 'says who has no operational name rather than printing their id twice' {
        Get-AuthorizedUsersText | Should -Match 'بلا اسم تشغيلي'
    }

    It 'escapes an alias an administrator typed' {
        Mock Get-AuthorizedUsers {
            @([pscustomobject]@{ UserId = 4242; Alias = '<b>مشرف</b>'; Role = 'operator'; Disabled = $false; AddedAt = ''; AddedByUserId = 0; LastActivityAt = '' })
        }

        $text = Get-AuthorizedUsersText

        $text | Should -Match '&lt;b&gt;'
        $text | Should -Not -Match '<b>مشرف'
    }

    It 'numbers the rows the same way the buttons are numbered' {
        Mock Get-AuthorizedUsers {
            @(
                [pscustomobject]@{ UserId = 11; Alias = 'أول'; Role = 'operator'; Disabled = $false; AddedAt = ''; AddedByUserId = 0; LastActivityAt = '' }
                [pscustomobject]@{ UserId = 22; Alias = 'ثانٍ'; Role = 'operator'; Disabled = $false; AddedAt = ''; AddedByUserId = 0; LastActivityAt = '' }
            )
        }

        Get-AuthorizedUsersText | Should -Match '2. <b>ثانٍ</b>'
        $buttons = @((Get-UsersAdminKeyboard).inline_keyboard | ForEach-Object { @($_) } | ForEach-Object { [string]$_['text'] })
        @($buttons | Where-Object { $_ -like '2.*ثانٍ*' }).Count | Should -Be 1
    }

    It 'names the last on-air action under the person who did it (P7)' {
        Mock Get-AuthorizedUsers {
            @([pscustomobject]@{ UserId = 99; Alias = 'مشغّل'; Role = 'operator'; Disabled = $false; AddedAt = ''; AddedByUserId = 0; LastActivityAt = '' })
        }
        $script:UserOperationHistory = @{}
        $script:UserOperationHistory['99'] = @([pscustomobject]@{ At = (Get-Date); OperationId = 'x'; Action = 'SHOW'; Result = 'success'; DurationMs = 1; Layer = 4; Target = 'urgent'; Values = '' })

        Get-AuthorizedUsersText | Should -Match 'آخر إجراء.*SHOW urgent'
    }

    It 'adds no action line for someone who never touched the air (P7)' {
        Mock Get-AuthorizedUsers {
            @([pscustomobject]@{ UserId = 98; Alias = 'جديد'; Role = 'operator'; Disabled = $false; AddedAt = ''; AddedByUserId = 0; LastActivityAt = '' })
        }
        $script:UserOperationHistory = @{}

        Get-AuthorizedUsersText | Should -Not -Match 'آخر إجراء'
    }
}

Describe 'The operations log reaches past the last ten' {
    BeforeEach {
        # Three days of a busy station: one operation every twenty minutes,
        # from two operators, with a failure every seventeenth.
        Mock Get-ReportRecords {
            $now = Get-Date
            $records = @(0..215 | ForEach-Object {
                    [pscustomobject]@{
                        When   = $now.AddMinutes(-20 * $_)
                        Action = 'SHOW'
                        Result = $(if ($_ % 17 -eq 0) { 'failed' } else { 'success' })
                        Target = "قالب رقم $_"
                        UserId = $(if ($_ % 2 -eq 0) { '101' } else { '202' })
                        Values = 'نص الخبر كما ظهر على الشاشة'
                        Count  = 0
                        Layer  = 4
                        OperationId = "air-$('{0:x32}' -f $_)"
                        DurationMs  = 120
                    }
                })
            # The caller's window is what decides which of these count.
            @{ Records = @($records | Where-Object { $_.When -ge $From -and $_.When -le $To }); Truncated = $false }
        }
        Mock Get-AuditOperatorName { if ($UserId -eq '101') { 'مشغّل الأخبار' } else { 'مخرج النشرة' } }
        Mock Test-Admin { $true }
        Mock Get-OperationSentence { "عرض «$Target»" }
    }

    It 'answers "what went out in the last 48 hours", which memory could not' {
        # The screen this extends holds twenty entries a person and forgets
        # them at a restart. This one reads audit.jsonl, so the window is the
        # only limit.
        $data = Get-OperationLogData -Hours 48
        $wider = Get-OperationLogData -Hours 72

        # 48 hours at one operation every twenty minutes is 144 of them.
        @($data.Records).Count | Should -BeGreaterThan 100
        @($wider.Records).Count | Should -BeGreaterThan @($data.Records).Count
        $data.Label | Should -Be 'آخر 48 ساعة'
        # Newest first: the screen is opened to ask what just happened.
        @($data.Records)[0].When | Should -BeGreaterThan @($data.Records)[-1].When
    }

    It 'shows one operator only their own operations' {
        $mine = Get-OperationLogData -Hours 72 -OnlyUserId 101
        @($mine.Records | Where-Object { $_.UserId -ne '101' }) | Should -BeNullOrEmpty
        $mine.Scope | Should -Be 'mine'
    }

    It 'leads with the verdict and stays inside what the bridge will send' {
        $blocks = @(Get-OperationLogBlocks -Hours 72)
        $json = (@{ blocks = $blocks; is_rtl = $true } | ConvertTo-Json -Depth 12 -Compress)

        $blocks[0].type | Should -Be 'heading'
        $blocks[1].text | Should -Match 'عملية'
        Test-RichPayloadSize -Length $json.Length | Should -BeTrue
        # Capped like every other table, and it says what it left out.
        @($blocks | Where-Object { $_.type -eq 'table' })[0].cells.Count | Should -Be 41
        $json | Should -Match 'صفًّا أقدم غير معروضة'
    }

    It 'names the operator only where the answer differs by row' {
        $everyone = @(Get-OperationLogBlocks -Hours 24)
        $mine = @(Get-OperationLogBlocks -Hours 24 -OnlyUserId 101)

        @($everyone | Where-Object { $_.type -eq 'table' })[0].cells[0].Count | Should -Be 5
        @($mine | Where-Object { $_.type -eq 'table' })[0].cells[0].Count | Should -Be 4
    }

    It 'says so plainly when the window is empty' {
        Mock Get-ReportRecords { @{ Records = @(); Truncated = $false } }
        $blocks = @(Get-OperationLogBlocks -Hours 24)
        @($blocks | Where-Object { $_.type -eq 'table' }) | Should -BeNullOrEmpty
        $blocks[1].text | Should -Match 'لم تُسجَّل أي عملية'
    }

    It 'marks the window being read and offers the other three' {
        $keyboard = Get-OperationLogKeyboard -Hours 48 -OnlyUserId 101 -ChatId 1 -UserId 1
        $labels = @(@($keyboard.inline_keyboard) | ForEach-Object { $_ } | ForEach-Object { $_.text })

        $labels | Should -Contain '• 48 ساعة'
        $labels | Should -Contain '24 ساعة'
        $labels | Should -Contain '72 ساعة'
        # Named as days: nobody asks for a hundred and sixty-eight hours.
        $labels | Should -Contain '7 أيام'
        # Two to a row, so a label stays wide enough to read on a phone.
        @($keyboard.inline_keyboard)[0].Count | Should -Be 2
        # Every row is a row, which is what one bare button once cost.
        foreach ($row in @($keyboard.inline_keyboard)) { , $row | Should -BeOfType ([System.Array]) }
    }

    It 'holds a week of a busy station inside what the bridge will send' {
        # The window the newsroom asked for. Nothing about it is new work:
        # the table caps at forty rows however wide the window is.
        $data = Get-OperationLogData -Hours 168
        $blocks = @(Get-OperationLogBlocks -Hours 168)
        $json = (@{ blocks = $blocks; is_rtl = $true } | ConvertTo-Json -Depth 12 -Compress)

        $data.Label | Should -Be 'آخر 7 أيام'
        # Not an exact 216: the newest record is stamped when the mock runs,
        # a moment after the window's own upper bound was taken.
        @($data.Records).Count | Should -BeGreaterThan 200
        Test-RichPayloadSize -Length $json.Length | Should -BeTrue
        @($blocks | Where-Object { $_.type -eq 'table' })[0].cells.Count | Should -Be 41
        $blocks[0].text | Should -Match 'آخر 7 أيام'
    }

    It 'offers everyone-s operations to an administrator and not to an operator' {
        @(@(Get-OperationLogKeyboard -Hours 24 -OnlyUserId 5 -ChatId 5 -UserId 5).inline_keyboard |
            ForEach-Object { $_ } | Where-Object { $_.callback_data -eq 'oplog:all:24' }) | Should -HaveCount 1

        Mock Test-Admin { $false }
        @(@(Get-OperationLogKeyboard -Hours 24 -OnlyUserId 5 -ChatId 5 -UserId 5).inline_keyboard |
            ForEach-Object { $_ } | Where-Object { $_.callback_data -eq 'oplog:all:24' }) | Should -BeNullOrEmpty
    }

    It 'gives an operator their own rows even when the callback asks for everyone' {
        # The guard is in the command, not only on the button: a callback can
        # arrive without one being pressed.
        Mock Test-Admin { $false }
        Mock Send-TelegramRichMessage { $script:LoggedBlocks = $Blocks; $true }

        Invoke-OperationLogCommand -ChatId 202 -UserId 202 -Hours 24 -AllUsers

        @($script:LoggedBlocks)[0].text | Should -Match 'عملياتي'
        @($script:LoggedBlocks)[0].text | Should -Not -Match 'كل المشغّلين'
    }

    It 'falls back to the text version, totals first' {
        Mock Send-TelegramRichMessage { $false }
        Mock Send-TelegramPagedText { $script:LoggedText = $Text }

        Invoke-OperationLogCommand -ChatId 101 -UserId 101 -Hours 48

        $script:LoggedText | Should -Match '<b>الإجمالي</b>'
    }
}

Describe 'The log can be read one past day at a time' {
    BeforeEach {
        Mock Get-ReportRecords {
            # One operation an hour for four days, so a day window can be told
            # apart from an hours window by its count.
            $now = Get-Date
            $records = @(0..95 | ForEach-Object {
                    [pscustomobject]@{
                        When = $now.AddHours(-$_); Action = 'SHOW'; Result = 'success'
                        Target = "قالب $_"; UserId = '101'; Values = ''; Count = 0; Layer = 4
                        OperationId = ''; DurationMs = 100
                    }
                })
            @{ Records = @($records | Where-Object { $_.When -ge $From -and $_.When -le $To }); Truncated = $false }
        }
        Mock Get-AuditOperatorName { 'مشغّل' }
        Mock Test-Admin { $true }
    }

    It 'names yesterday the way a person says it, with the date beside it' {
        $yesterday = (Get-Date).Date.AddDays(-1)
        $data = Get-OperationLogData -Day $yesterday

        $data.IsDay | Should -BeTrue
        $data.Label | Should -Be "أمس · $($yesterday.ToString('yyyy-MM-dd'))"
        # The whole day, not a window ending now.
        $data.From | Should -Be $yesterday
        $data.To.Date | Should -Be $yesterday
        @($data.Records).Count | Should -Be 24
    }

    It 'walks days with arrows and never offers one past today' {
        $today = (Get-Date).Date
        $onToday = @(Get-OperationLogKeyboard -Day $today -OnlyUserId 101 -ChatId 1 -UserId 1).inline_keyboard |
            ForEach-Object { $_ } | ForEach-Object { $_.callback_data }
        $onYesterday = @(Get-OperationLogKeyboard -Day $today.AddDays(-1) -OnlyUserId 101 -ChatId 1 -UserId 1).inline_keyboard |
            ForEach-Object { $_ } | ForEach-Object { $_.callback_data }

        $onToday | Should -Contain "oplog:day:$($today.AddDays(-1).ToString('yyyy-MM-dd'))"
        @($onToday | Where-Object { $_ -eq "oplog:day:$($today.AddDays(1).ToString('yyyy-MM-dd'))" }) | Should -BeNullOrEmpty
        # From yesterday, today is a day you can walk forward to.
        $onYesterday | Should -Contain "oplog:day:$($today.ToString('yyyy-MM-dd'))"
        # And a way back to the hours windows.
        $onYesterday | Should -Contain 'oplog:48'
    }

    It 'offers yesterday from the hours view' {
        $labels = @(Get-OperationLogKeyboard -Hours 48 -OnlyUserId 101 -ChatId 1 -UserId 1).inline_keyboard |
            ForEach-Object { $_ } | ForEach-Object { $_.callback_data }
        $labels | Should -Contain "oplog:day:$((Get-Date).Date.AddDays(-1).ToString('yyyy-MM-dd'))"
    }

    It 'refuses a day it cannot honestly answer for' {
        $today = (Get-Date).Date
        $yesterday = $today.AddDays(-1)
        $day = [datetime]::MinValue
        Get-BridgeLogDay -Value ($yesterday.ToString('yyyy-MM-dd')) -Result ([ref]$day) | Should -BeTrue
        $day | Should -Be $yesterday

        # Tomorrow has nothing in it by definition; so has a day past the
        # walk's limit, but for a reason the reader would have to guess at.
        Get-BridgeLogDay -Value ($today.AddDays(1).ToString('yyyy-MM-dd')) -Result ([ref]$day) | Should -BeFalse
        Get-BridgeLogDay -Value ($today.AddDays(-400).ToString('yyyy-MM-dd')) -Result ([ref]$day) | Should -BeFalse
        Get-BridgeLogDay -Value 'ليس تاريخًا' -Result ([ref]$day) | Should -BeFalse
        Get-BridgeLogDay -Value '' -Result ([ref]$day) | Should -BeFalse
    }
}

Describe 'The log screen says which period it covers' {
    It 'stamps an older line with its date and leaves today bare' {
        # Fifty restored entries reach back days, and "07:22" alone means one
        # of four mornings.
        Format-AuditTrailStamp -At (Get-Date) | Should -Match '^\d{2}:\d{2}:\d{2}$'
        Format-AuditTrailStamp -At (Get-Date).AddDays(-1) | Should -Match '^\d{2}-\d{2} \d{2}:\d{2}:\d{2}$'
    }

    It 'states the period and the count above the lines' {
        $script:AuditTrail.Clear()
        $script:AuditTrail.Add('09-07 21:40:03 سطر قديم')
        $script:AuditTrail.Add('08:15:00 سطر اليوم')
        Mock Send-TelegramPagedText { $script:Shown = $Text }

        Invoke-AuditCommand -ChatId 101 -UserId 101

        $script:Shown | Should -Match 'الفترة: 09-07 21:40:03 ← 08:15:00'
        $script:Shown | Should -Match 'المعروض: 2 من 2'
        # And a way on to the windowed log, which is what the reader wants
        # next when twenty lines are not enough.
        @(Get-AuditScreenKeyboard).inline_keyboard | ForEach-Object { $_ } |
            ForEach-Object { $_.callback_data } | Should -Contain 'oplog:48'
    }

    It 'says a dash rather than throwing on a line it cannot read' {
        Get-AuditTrailStamp -Line 'بلا طابع زمني' | Should -Be '—'
        Get-AuditTrailStamp -Line '' | Should -Be '—'
        Get-AuditTrailStamp -Line $null | Should -Be '—'
    }
}

Describe 'The access requests screen shows what was decided' {
    BeforeEach {
        $script:PendingApprovals.Clear()
        $script:UserProfiles.Clear()
        Mock Get-AuditOperatorName { if ($UserId -eq '11') { 'أحمد' } else { 'مهنّد' } }
        Mock Get-UserDisplayName { 'مستخدم قديم' }
        Mock Get-ReportRecords {
            @{ Truncated = $false; Records = @(
                    [pscustomobject]@{ When = (Get-Date).AddHours(-2); Result = 'approved'; Target = '4321'
                        UserId = '11'; Values = 'معاذ - الأخبار'; Action = 'approve'; Layer = 0; Count = 0
                        OperationId = ''; DurationMs = 0 }
                    [pscustomobject]@{ When = (Get-Date).AddHours(-3); Result = 'rejected'; Target = '9999'
                        UserId = '22'; Values = ''; Action = 'reject'; Layer = 0; Count = 0
                        OperationId = ''; DurationMs = 0 }
                ) }
        }
    }

    It 'shows who was let in, who was turned away, and who is still waiting' {
        # A rejection leaves no profile and no roster entry, so without the
        # audit row the screen would show only half the history.
        $script:PendingApprovals[[long]777] = @{ Name = 'طالب جديد'; ChatId = 777; UserId = 777; RequestedAt = (Get-Date).AddMinutes(-40) }

        $rows = @(Get-AccessHistoryRows)

        @($rows | Where-Object { $_.State -eq 'approved' })[0].UserId | Should -Be '4321'
        @($rows | Where-Object { $_.State -eq 'approved' })[0].DecidedBy | Should -Be 'أحمد'
        @($rows | Where-Object { $_.State -eq 'rejected' })[0].UserId | Should -Be '9999'
        @($rows | Where-Object { $_.State -eq 'pending' })[0].Name | Should -Be 'طالب جديد'
    }

    It 'keeps an approval made before decisions were recorded as data' {
        # From the roster, which is the only place it exists.
        $script:UserProfiles['5555'] = @{ AddedAt = (Get-Date).AddDays(-9).ToString('o'); AddedByUserId = 22; LastActivityAt = '' }

        $rows = @(Get-AccessHistoryRows)

        @($rows | Where-Object { $_.UserId -eq '5555' }).Count | Should -Be 1
        @($rows | Where-Object { $_.UserId -eq '5555' })[0].DecidedBy | Should -Be 'مهنّد'
    }

    It 'does not show one approval twice when both sources have it' {
        $script:UserProfiles['4321'] = @{ AddedAt = (Get-Date).AddHours(-2).ToString('o'); AddedByUserId = 11; LastActivityAt = '' }
        @(Get-AccessHistoryRows | Where-Object { $_.UserId -eq '4321' }) | Should -HaveCount 1
    }

    It 'tables the three states with a verdict above them' {
        $blocks = @(Get-AccessHistoryBlocks)
        $json = (@{ blocks = $blocks; is_rtl = $true } | ConvertTo-Json -Depth 12 -Compress)

        $blocks[0].type | Should -Be 'heading'
        $blocks[1].text | Should -Match '✅ 1 · ❌ 1'
        Test-RichPayloadSize -Length $json.Length | Should -BeTrue
        # And it admits what it cannot know about the past.
        $json | Should -Match 'الطلبات المرفوضة قبل هذا الإصدار غير مسجّلة'
    }

    It 'is reachable from the pending screen and refused to an operator' {
        @(Get-PendingKeyboard).inline_keyboard | ForEach-Object { $_ } |
            ForEach-Object { $_.callback_data } | Should -Contain 'access:history'

        Mock Test-CallbackAdmin { $false }
        Mock Invoke-AccessHistoryCommand { $script:Opened = $true }
        Mock Confirm-TelegramCallback { }
        Mock Test-Authorized { $true }
        $script:Opened = $false

        Invoke-CallbackQuery -CallbackQuery ([pscustomobject]@{
                id = '9'; data = 'access:history'
                message = [pscustomobject]@{ chat = [pscustomobject]@{ id = 5; type = 'private' } }
                from = [pscustomobject]@{ id = 5; first_name = 'x' }
            })

        $script:Opened | Should -BeFalse
    }
}


Describe 'A refused request changes nothing on air' {
    # The rule this file is here to hold: nothing that alters the channel may
    # run before the answer to "may they" is known. It was broken in the one
    # place where the effect looked like housekeeping rather than an action -
    # pulling the bulletin down for an urgent that had not been allowed yet.
    BeforeEach {
        Mock Send-TelegramMessage { }
        Mock Show-TitlerTemplate { [pscustomobject]@{ Success = $true; EventId = '{A}' } }
        Mock Hide-TitlerTemplate { [pscustomobject]@{ Success = $true; Error = '' } }
        Mock Clear-MojazForUrgent { $true }
        Mock Get-TemplateStore {
            [pscustomobject]@{ Map = @{ Urgent = [pscustomobject]@{ Key = 'Urgent'; Layer = 7; Path = 'urgent.cintitle'; FieldTypes = @{} } }; Order = @('Urgent'); Errors = @() }
        }
    }

    It 'pulls no bulletin down for an urgent the operator may not show' {
        # An operator allowed on the bot but not on this template took the
        # bulletin off air and was THEN refused: a denial that changed the
        # channel.
        Mock Test-TemplateAccess { [pscustomobject]@{ Allowed = $true; Reason = '' } }
        Mock Test-TemplateShowPolicy { [pscustomobject]@{ Allowed = $false; Reason = 'قالب للمشرفين' } }

        $result = Invoke-ShowTemplateResult -Key 'Urgent' -ChatId 10 -UserId 10

        $result.Success | Should -BeFalse
        Should -Invoke Clear-MojazForUrgent -Times 0 -Exactly
        Should -Invoke Show-TitlerTemplate -Times 0 -Exactly
    }

    It 'pulls no bulletin down for an urgent the operator may not reach at all' {
        Mock Test-TemplateAccess { [pscustomobject]@{ Allowed = $false; Reason = 'غير مصرّح' } }

        Invoke-ShowTemplateResult -Key 'Urgent' -ChatId 10 -UserId 10 | Out-Null

        Should -Invoke Clear-MojazForUrgent -Times 0 -Exactly
        Should -Invoke Show-TitlerTemplate -Times 0 -Exactly
    }
}

Describe 'Weekly notices (T-31)' {
    BeforeEach {
        Mock Write-BridgeLog { }
        $script:OrigPeak = $script:RichPayloadPeak
        $script:OrigLastUsed = @{} + $script:TemplateLastUsed
        $script:OrigAlertHistory = @{} + $script:AlertHistory
        $script:RichPayloadPeak = @{ Length = 0; Screen = '' }
        $script:TemplateLastUsed = @{}
        $script:AlertHistory = @{}
    }

    AfterEach {
        $script:RichPayloadPeak = $script:OrigPeak
        $script:TemplateLastUsed = $script:OrigLastUsed
        $script:AlertHistory = $script:OrigAlertHistory
    }

    It 'names a screen approaching its payload cap' {
        $script:RichPayloadPeak = @{ Length = 9000; Screen = 'دليل الجسر' }
        Mock Get-TemplateStore { [pscustomobject]@{ Map = @{} } }
        $text = Get-WeeklyNoticesText
        $text | Should -Match 'قريبة من حدّها'
        $text | Should -Match 'دليل الجسر'
    }

    It 'lists templates unused for a month and repeats under one cause' {
        Mock Get-TemplateStore {
            [pscustomobject]@{ Map = @{ old = @{}; fresh = @{} } }
        }
        $script:TemplateLastUsed['fresh'] = [datetime]::UtcNow
        $script:AlertHistory['تعذّر التقاط #'] = @((Get-Date).AddHours(-5), (Get-Date).AddHours(-3), (Get-Date).AddHours(-1))
        $text = Get-WeeklyNoticesText
        $text | Should -Match 'بلا استعمال'
        $text | Should -Match 'old'
        $text | Should -Not -Match 'fresh —'
        $text | Should -Match 'فشل متكرر'
    }

    It 'names changed settings but never their values' {
        # The example config differs from defaults in dozens of places, so
        # the signal fires here by construction. What must never happen is
        # a value - which can be a secret - riding along with the name.
        Mock Get-TemplateStore { [pscustomobject]@{ Map = @{} } }
        $text = Get-WeeklyNoticesText
        $text | Should -Match 'إعدادات معدّلة'
        $text | Should -Match '<code>EnableAnnouncements</code>'
        $leak = [string](Get-JsonProp $config.Settings 'AnnouncementMaxLength')
        if (-not [string]::IsNullOrWhiteSpace($leak)) {
            $text | Should -Not -Match ([regex]::Escape($leak))
        }
    }

    It 'stays valid HTML inside the weekly digest' {
        # Test-BridgeTelegramHtml lives in Bridge.Tests.ps1, so this file
        # enforces the same two rules directly: escape everything human, and
        # never nest code inside bold (the API refuses the whole message).
        Mock Get-TemplateStore { [pscustomobject]@{ Map = @{ old = @{} } } }
        $script:AlertHistory['تعذّر التقاط #'] = @((Get-Date).AddHours(-5), (Get-Date).AddHours(-3), (Get-Date).AddHours(-1))
        $text = Get-WeeklyNoticesText
        $text | Should -Not -Match '<(b|i|u|s)>[^<]*<(code|pre)>'
        foreach ($tag in @('b', 'code', 'blockquote')) {
            ([regex]::Matches($text, "<$tag[ >]").Count) | Should -Be ([regex]::Matches($text, "</$tag>").Count)
        }
        (Get-UsageDigestText) | Should -Match 'ما لاحظه الجسر'
    }
}

Describe 'Flow timing (T-16)' {
    BeforeEach {
        Mock Write-BridgeLog { }
        Mock Send-TelegramMessage { }
        $script:OrigTimings = @{} + $script:ShowFlowTimings
        $script:OrigAbandoned = @{} + $script:AbandonedDrafts
        $script:ShowFlowTimings = @{}
        $script:AbandonedDrafts = @{}
    }

    AfterEach {
        $script:ShowFlowTimings = $script:OrigTimings
        $script:AbandonedDrafts = $script:OrigAbandoned
        Clear-PendingState -ChatId 99
    }

    It 'counts an expired show flow against its template, never its values' {
        # Three abandoned drafts on one template mean a hard template, and
        # the count must not carry a single word the operator typed.
        Set-PendingState -ChatId 99 -State @{
            Mode = 'show_fields'; TemplateKey = 'urgent'
            Values = @{ 'Headline.Text' = 'secret headline' }; UserId = 99
        }
        (Get-PendingState -ChatId 99).StartedAt = (Get-Date).AddHours(-10)
        Update-PendingExpiry
        $script:AbandonedDrafts['قالب urgent'] | Should -Be 1
        (@($script:AbandonedDrafts.Keys) -join ' ') | Should -Not -Match 'secret headline'
    }

    It 'ranks templates slowest-first with honest averages' {
        $script:ShowFlowTimings['ticker'] = @{ Count = 2; TotalSeconds = 100 }
        $script:ShowFlowTimings['urgent'] = @{ Count = 4; TotalSeconds = 120 }
        $text = Get-FlowTimingText
        $text | Should -Match 'زمن النشر'
        $text.IndexOf('ticker') | Should -BeLessThan ($text.IndexOf('urgent'))
        $text | Should -Match 'متوسط 50 ث'
        $text | Should -Match 'متوسط 30 ث'
    }

    It 'stays silent when nothing was measured and nothing was dropped' {
        Get-FlowTimingText | Should -Be ''
    }

    It 'rides the weekly digest beside the other observations' {
        $script:ShowFlowTimings['ticker'] = @{ Count = 1; TotalSeconds = 45 }
        $script:AbandonedDrafts['شريط الأخبار'] = 2
        Mock Get-TemplateStore { [pscustomobject]@{ Map = @{} } }
        $digest = Get-UsageDigestText
        $digest | Should -Match 'زمن النشر والمسودات'
        $digest | Should -Match 'مسودات مهجورة'
    }
}

Describe 'Material end alerts (F4)' {
    BeforeEach {
        Mock Write-BridgeLog { }
        Mock Send-AdminBroadcast { }
        $script:OrigEndLead = Get-JsonProp $config.Settings 'MaterialEndAlertMinutes'
        $script:OrigEndCheck = $script:LastMaterialEndCheck
        $script:OrigEndAlertId = $script:LastMaterialEndAlertId
        $config.Settings | Add-Member -NotePropertyName MaterialEndAlertMinutes -NotePropertyValue 0 -Force
        $script:LastMaterialEndCheck = [datetime]::MinValue
        $script:LastMaterialEndAlertId = ''
    }

    AfterEach {
        $config.Settings | Add-Member -NotePropertyName MaterialEndAlertMinutes -NotePropertyValue $script:OrigEndLead -Force
        $script:LastMaterialEndCheck = $script:OrigEndCheck
        $script:LastMaterialEndAlertId = $script:OrigEndAlertId
    }

    It 'stays silent while the lead is zero' {
        Mock Get-AirMaterialSchedule { throw 'must not fetch while disabled' }
        Update-MaterialEndWatchdog
        Should -Invoke Send-AdminBroadcast -Times 0 -Exactly
    }

    It 'warns once per material as its end enters the lead' {
        $config.Settings | Add-Member -NotePropertyName MaterialEndAlertMinutes -NotePropertyValue 5 -Force
        $now = [datetimeoffset]::Now
        Mock Get-AirMaterialSchedule {
            [pscustomobject]@{ Success = $true; Error = ''; Items = @(
                    @{ Id = '{aaaaaaaa-0000-0000-0000-000000000001}'; Name = 'الفقرة المسائية'
                        ScheduledAt = $now.AddMinutes(-50).ToString('o'); Duration = [timespan]::FromMinutes(51) }
                ) }
        }
        Update-MaterialEndWatchdog
        $script:LastMaterialEndCheck = [datetime]::MinValue
        Update-MaterialEndWatchdog
        Should -Invoke Send-AdminBroadcast -Times 1 -Exactly -ParameterFilter { $Urgent -and $Text -match 'الفقرة المسائية' }
    }

    It 'says nothing while the end is still beyond the lead' {
        $config.Settings | Add-Member -NotePropertyName MaterialEndAlertMinutes -NotePropertyValue 2 -Force
        $now = [datetimeoffset]::Now
        Mock Get-AirMaterialSchedule {
            [pscustomobject]@{ Success = $true; Error = ''; Items = @(
                    @{ Id = '{bbbbbbbb-0000-0000-0000-000000000002}'; Name = 'حلقة اليوم'
                        ScheduledAt = $now.AddMinutes(-10).ToString('o'); Duration = [timespan]::FromHours(1) }
                ) }
        }
        Update-MaterialEndWatchdog
        Should -Invoke Send-AdminBroadcast -Times 0 -Exactly
    }
}

Describe 'Engine health screen (F9)' {
    BeforeEach {
        Mock Write-BridgeLog { }
        Mock Send-TelegramMessage { }
        $script:OrigEngineHealth = Get-Setting 'EnableEngineHealth'
        $script:OrigEngineDropped = $script:LastEngineDropped
        $script:LastEngineDropped = -1
    }

    AfterEach {
        $config.Settings | Add-Member -NotePropertyName EnableEngineHealth -NotePropertyValue ([bool]$script:OrigEngineHealth) -Force
        $script:LastEngineDropped = $script:OrigEngineDropped
    }

    It 'stays off by default and says how to turn it on' {
        Mock Get-AirTelemetryStatus { throw 'must not measure while disabled' }
        Show-EngineHealthScreen -ChatId 7 -UserId 7
        Should -Invoke Send-TelegramMessage -Times 1 -Exactly -ParameterFilter { $Text -match 'معطلة افتراضيًا' }
    }

    It 'hides its own button while disabled' {
        $flat = @((Get-HealthCenterKeyboard).inline_keyboard | ForEach-Object { @($_) } | ForEach-Object { $_['callback_data'] })
        $flat | Should -Not -Contain 'menu:enginehealth'
    }

    It 'leads with a verdict, then frames, license and programme' {
        $config.Settings | Add-Member -NotePropertyName EnableEngineHealth -NotePropertyValue $true -Force
        Mock Get-AirTelemetryStatus {
            [pscustomobject]@{ Success = $true; Healthy = $true; SampleCount = 60; OutputCount = 1500L; DroppedCount = 4L; NoInputSignal = 0L; AverageReadTime = 1.2; MaxReadErrorRate = 0; MaxHeartbeat = 680L; DroppedPercent = 0; Issues = @(); Error = '' }
        }
        Mock Get-AirVideoStatus { [pscustomobject]@{ Success = $true; ActiveId = 'x'; CuedId = ''; OutputState = 'Normal'; License = 'Licensed'; Error = '' } }
        Mock Get-AirMaterialNowNext { '▶️ الجاري: حلقة اليوم' }
        Show-EngineHealthScreen -ChatId 7 -UserId 7
        Show-EngineHealthScreen -ChatId 7 -UserId 7
        Should -Invoke Send-TelegramMessage -Times 2 -Exactly -ParameterFilter { $Text -match 'صحة المحرك' -and $Text -match 'سليم' -and $Text -match 'الترخيص' -and $Text -match 'الجاري' }
        $flat = @((Get-HealthCenterKeyboard).inline_keyboard | ForEach-Object { @($_) } | ForEach-Object { $_['callback_data'] })
        $flat | Should -Contain 'menu:enginehealth'
    }

    It 'reports new drops as a delta, not the lifetime counter' {
        $config.Settings | Add-Member -NotePropertyName EnableEngineHealth -NotePropertyValue $true -Force
        Mock Get-AirVideoStatus { [pscustomobject]@{ Success = $true; ActiveId = ''; CuedId = ''; OutputState = 'Normal'; License = ''; Error = '' } }
        Mock Get-AirMaterialNowNext { '' }
        Mock Get-AirTelemetryStatus {
            [pscustomobject]@{ Success = $true; Healthy = $true; SampleCount = 60; OutputCount = 1500L; DroppedCount = 10L; NoInputSignal = 0L; AverageReadTime = 1.2; MaxReadErrorRate = 0; MaxHeartbeat = 680L; DroppedPercent = 0; Issues = @(); Error = '' }
        }
        Show-EngineHealthScreen -ChatId 7 -UserId 7
        Mock Get-AirTelemetryStatus {
            [pscustomobject]@{ Success = $true; Healthy = $true; SampleCount = 60; OutputCount = 1560L; DroppedCount = 13L; NoInputSignal = 0L; AverageReadTime = 1.2; MaxReadErrorRate = 0; MaxHeartbeat = 680L; DroppedPercent = 0; Issues = @(); Error = '' }
        }
        Show-EngineHealthScreen -ChatId 7 -UserId 7
        Should -Invoke Send-TelegramMessage -Times 1 -Exactly -ParameterFilter { $Text -match '\+3 منذ آخر فحص' }
    }
}

Describe 'Handover auto summary (F7)' {
    BeforeEach {
        $script:OrigTrail = @($script:AuditTrail)
        $script:OrigCauses = @{} + $script:AlertHistory
        $script:AuditTrail.Clear()
        $script:AlertHistory = @{}
    }

    AfterEach {
        $script:AuditTrail.Clear()
        foreach ($line in $script:OrigTrail) { $script:AuditTrail.Add($line) }
        $script:AlertHistory = $script:OrigCauses
    }

    It 'puts the newest failure first, then the most repeated cause' {
        $script:AuditTrail.Add('12:00:00 ✅ عرض عاجل')
        $script:AuditTrail.Add('12:05:00 ❌ فشل عرض الشريط: انتهت المهلة')
        $script:AuditTrail.Add('12:10:00 ⛔ رُفض العرض: طبقة محجوزة')
        $script:AlertHistory['تعذّر التقاط #'] = @((Get-Date).AddHours(-3), (Get-Date).AddHours(-2), (Get-Date).AddHours(-1))
        $summary = @(Get-HandoverAutoSummary)
        $summary.Count | Should -Be 3
        $summary[0] | Should -Match 'رُفض العرض'
        $summary[1] | Should -Match 'فشل عرض الشريط'
        $summary[2] | Should -Match 'يتكرر'
    }

    It 'stays quiet when there is nothing worth handing over' {
        $script:AuditTrail.Add('12:00:00 ✅ عرض عاجل')
        @(Get-HandoverAutoSummary).Count | Should -Be 0
    }
}

Describe 'Shift readiness at a glance (P5)' {
    BeforeEach {
        Mock Write-BridgeLog { }
        Mock Send-TelegramMessage { }
        $script:OnAir = @{}
        $script:PendingState = @{}
        $script:NewsTickerDraft = $null
        $script:DeadChats = @{}
        $script:PinnedRecurrences = @{}
        $script:ManualQuietUntil = [datetime]::MinValue
        $config.Settings | Add-Member -NotePropertyName QuietHoursEnabled -NotePropertyValue $false -Force
    }

    It 'declares ready when nothing hangs over the shift' {
        Show-ShiftReadinessScreen -ChatId 101 -UserId 101
        Should -Invoke Send-TelegramMessage -Times 1 -Exactly -ParameterFilter { $Text -match 'جاهز ✅' }
    }

    It 'names every open item instead of a bare not-ready' {
        $script:OnAir[4] = @{ Key = 'urgent' }
        $script:PendingState[[long]202] = @{ Mode = 'show_fields' }
        $script:NewsTickerDraft = [ordered]@{ OwnerUserId = 303 }
        $script:DeadChats['404'] = @{ Since = 'x'; LastError = 'y'; Strikes = 3 }
        $script:PinnedRecurrences['عطل'] = @{ 101 = 55 }
        Show-ShiftReadinessScreen -ChatId 101 -UserId 101
        Should -Invoke Send-TelegramMessage -Times 1 -Exactly -ParameterFilter {
            $Text -match 'على الهواء' -and $Text -match 'معلقة' -and $Text -match 'مسودة' -and
            $Text -match 'محجورة' -and $Text -match 'مثبّتة' -and $Text -notmatch 'جاهز ✅'
        }
    }
}

Describe 'Disabled guards on the readiness screen' {
    BeforeEach {
        Mock Write-BridgeLog { }
        Mock Send-TelegramMessage { }
        $script:OnAir = @{}
        $script:PendingState = @{}
        $script:NewsTickerDraft = $null
        $script:DeadChats = @{}
        $script:PinnedRecurrences = @{}
        $script:ManualQuietUntil = [datetime]::MinValue
        # Every guard put in its SAFE position, so a test that expects a
        # warning is provoking it rather than inheriting a default.
        foreach ($safe in @(
                @{ Name = 'QuietHoursEnabled'; Value = $false }
                @{ Name = 'MaintenanceMode'; Value = $false }
                @{ Name = 'SchedulePaused'; Value = $false }
                @{ Name = 'EnableSafeRollback'; Value = $true }
                @{ Name = 'ConfirmLayerRemoval'; Value = $true }
                @{ Name = 'RequireUserLevelAuth'; Value = $true }
                @{ Name = 'EnableFullTemplateManagement'; Value = $false }
                @{ Name = 'BlockRejectedRequesters'; Value = $true }
                @{ Name = 'LeaveUnknownGroups'; Value = $true }
                @{ Name = 'EnableDpapiSecrets'; Value = $true }
                @{ Name = 'NotifyAdminsOnMissingGraphic'; Value = $true }
                @{ Name = 'EnableTextChecks'; Value = $true }
                @{ Name = 'TemplateTestLayer'; Value = 9 }
            )) {
            $config.Settings | Add-Member -NotePropertyName $safe.Name -NotePropertyValue $safe.Value -Force
        }
    }

    It 'says nothing is off when every guard is in its safe position' {
        @(Get-DisabledGuardLines).Count | Should -Be 0
        Show-ShiftReadinessScreen -ChatId 101 -UserId 101
        Should -Invoke Send-TelegramMessage -Times 1 -Exactly -ParameterFilter { $Text -match 'لا حماية معطّلة' }
    }

    It 'names the consequence and the setting for each guard that is off' {
        # The exact shape this was written for: a bridge on its own defaults,
        # where undo and the test layer ship disabled and nothing said so.
        $config.Settings | Add-Member -NotePropertyName EnableSafeRollback -NotePropertyValue $false -Force
        $config.Settings | Add-Member -NotePropertyName TemplateTestLayer -NotePropertyValue 0 -Force

        $reported = @(Get-DisabledGuardLines)
        $reported.Count | Should -Be 2
        ($reported -join "`n") | Should -Match 'لا تراجع'
        ($reported -join "`n") | Should -Match 'EnableSafeRollback'
        ($reported -join "`n") | Should -Match 'لا طبقة تجربة'
        ($reported -join "`n") | Should -Match 'TemplateTestLayer'
    }

    It 'keeps a disabled guard out of the ready verdict' {
        # A standing configuration choice must not make a clean shift read
        # dirty: a verdict that can never turn green stops being read.
        $config.Settings | Add-Member -NotePropertyName EnableSafeRollback -NotePropertyValue $false -Force
        Show-ShiftReadinessScreen -ChatId 101 -UserId 101
        Should -Invoke Send-TelegramMessage -Times 1 -Exactly -ParameterFilter {
            $Text -match 'جاهز ✅' -and $Text -match 'حمايات معطّلة'
        }
    }
}

Describe 'Operation log keyboard emits no dead buttons' {
    BeforeEach {
        Mock Test-Admin { $true }
        Mock Get-TemplateIndex { 3 }
    }

    It 'offers no day button while a filter is on, because no handler reads one' {
        # The shape this was written for: a filtered window button carries
        # its filter, and "oplogu:day:2026-09-14" matches no handler at all -
        # so the button was dead, which reads as a broken screen rather than
        # a missing feature.
        $filtered = Get-OperationLogKeyboard -Hours 24 -ChatId 101 -UserId 101 -PickedUserId 77
        $data = @($filtered.inline_keyboard | ForEach-Object { $_ } | ForEach-Object { [string]$_.callback_data })

        @($data | Where-Object { $_ -match ':day:' }).Count | Should -Be 0
        # And what it does carry is the shape its handler parses: hours, then
        # the picked operator.
        @($data | Where-Object { $_ -match '^oplogu:\d+:77$' }).Count | Should -BeGreaterThan 0
    }

    It 'keeps the day button when nothing is filtered' {
        $plain = Get-OperationLogKeyboard -Hours 24 -ChatId 101 -UserId 101
        $data = @($plain.inline_keyboard | ForEach-Object { $_ } | ForEach-Object { [string]$_.callback_data })

        @($data | Where-Object { $_ -match ':day:' }).Count | Should -BeGreaterThan 0
    }

    It 'hands back an unfiltered keyboard after exporting my own operations' {
        # The defect was in the export, not the keyboard: it passed OnlyUserId
        # as PickedUserId, so "my operations" came back offering to remove a
        # filter nobody set - with the all-users toggle gone behind it. An
        # empty window is used so the export returns before touching disk.
        Mock Read-AuditRecords { @() }
        $script:ExportedMarkup = $null
        Mock Send-TelegramMessage { $script:ExportedMarkup = $ReplyMarkup }

        Export-OperationLogCsv -ChatId 101 -UserId 101 -Hours 24 -OnlyUserId 101

        $labels = @($script:ExportedMarkup.inline_keyboard | ForEach-Object { $_ } | ForEach-Object { [string]$_.text }) -join ' '
        $labels | Should -Not -Match 'أزل التصفية'
        $labels | Should -Match 'كل المشغّلين'
    }

    It 'treats my own operations as a scope, not a filter to be removed' {
        # OnlyUserId is set for "mine" too; only an administrator picking
        # somebody else is a filter. Conflating them offered "remove filter"
        # over a view nobody had filtered, and hid the all-users toggle.
        $mine = Get-OperationLogKeyboard -Hours 24 -OnlyUserId 101 -ChatId 101 -UserId 101
        $labels = @($mine.inline_keyboard | ForEach-Object { $_ } | ForEach-Object { [string]$_.text })

        ($labels -join ' ') | Should -Not -Match 'أزل التصفية'
        ($labels -join ' ') | Should -Match 'كل المشغّلين'
    }
}
