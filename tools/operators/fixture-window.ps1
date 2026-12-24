param([int]$OwnerId)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework
$window = [Windows.Window]::new()
$window.Title = 'HCompass Test Board'
$window.ShowActivated = $true
$window.WindowStartupLocation = 'CenterScreen'
$window.Width = 340
$window.Height = 150
$panel = [Windows.Controls.StackPanel]::new()
$line = [Windows.Controls.TextBox]::new()
$button = [Windows.Controls.Button]::new()
$button.Content = 'Save'
$result = [Windows.Controls.TextBlock]::new()
$result.Text = 'Ready'
[Windows.Automation.AutomationProperties]::SetAutomationId($line,'Message')
[Windows.Automation.AutomationProperties]::SetAutomationId($button,'Save')
[Windows.Automation.AutomationProperties]::SetAutomationId($result,'Result')
$button.Add_Click({ $result.Text = 'Saved ' + $line.Text })
foreach ($control in @($line,$button,$result)) { [void]$panel.Children.Add($control) }
$window.Content = $panel
$window.Add_ContentRendered({[void]$line.Focus();[Console]::WriteLine('ready')})
$timer = [Windows.Threading.DispatcherTimer]::new()
$timer.Interval = [TimeSpan]::FromSeconds(5)
$timer.Add_Tick({ if (-not (Get-Process -Id $OwnerId -ErrorAction SilentlyContinue)) { $window.Close() } })
$timer.Start()
[void]$window.ShowDialog()
