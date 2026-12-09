#requires -Version 7
. (Join-Path $PSScriptRoot 'Bridge.TestContext.ps1')

Describe 'Removal performer presentation' {
    BeforeEach {
        Mock Test-TemplateAccess { @{ Allowed = $true } }
        Mock Test-MaintenanceControl { $true }
        Mock Hide-TitlerTemplate { @{ Success = $true } }
        Mock Exit-TitlerScene { @{ Success = $true } }
        Mock Sync-LayerAfterOperatorAction { }
        Mock Stop-MojazForLayer { }
        Mock Stop-UrgentBoardForLayer { }
        Mock Stop-GraphicRecoveryForLayer { }
        Mock Remove-OnAirRecord { }
        Mock Start-AirOperation { }
        Mock Write-AirOperationResult { }
        Mock Add-AuditEntry { }
        Mock Write-BridgeLog { }
        Mock Send-TemplateAirNotice { }
        Mock Send-TelegramMessage { }
        Mock Format-UserAuditActor { 'Fixture setter/operator (101)' }
        $script:OnAir = @{ 4 = @{ Key = 'urgent'; At = (Get-Date) } }
    }

    It '<command> labels system ending without attributing it to the historical user' -TestCases @(
        @{ command = 'Invoke-HideLayer'; action = 'HIDE' }
        @{ command = 'Invoke-ExitLayer'; action = 'EXIT' }
    ) {
        param($command, $action)
        & $command -Layer 4 -ChatId 101 -UserId 101 -Quiet -System | Should -BeTrue
        Should -Invoke Send-TemplateAirNotice -Times 1 -Exactly -ParameterFilter {
            $ActorName -eq (T 'flow.removalSystemActor') -and $ActorName -notmatch '101|Fixture'
        }
        Should -Invoke Add-AuditEntry -Times 1 -Exactly -ParameterFilter {
            $Message -like "*$(T 'flow.removalSystemActor')*" -and $Message -notmatch '101|Fixture'
        }
        Should -Invoke Write-AirOperationResult -Times 1 -Exactly -ParameterFilter {
            $UserId -eq 101 -and $Result -eq 'success'
        }
        Should -Invoke Format-UserAuditActor -Times 0 -Exactly
        Should -Invoke Send-TelegramMessage -Times 0 -Exactly
    }

    It '<command> still attributes human removal to the actual operator' -TestCases @(
        @{ command = 'Invoke-HideLayer' }
        @{ command = 'Invoke-ExitLayer' }
    ) {
        param($command)
        & $command -Layer 4 -ChatId 101 -UserId 101 -Quiet | Should -BeTrue
        Should -Invoke Send-TemplateAirNotice -Times 1 -Exactly -ParameterFilter {
            $ActorName -eq 'Fixture setter/operator (101)'
        }
        Should -Invoke Format-UserAuditActor -Times 1 -Exactly -ParameterFilter { $UserId -eq 101 }
        Should -Invoke Send-TelegramMessage -Times 0 -Exactly
    }
}
