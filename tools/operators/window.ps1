$ErrorActionPreference = 'Stop'
[Console]::InputEncoding = [Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
$request = [Console]::In.ReadToEnd() | ConvertFrom-Json
$process = Get-Process -Id ([int]$request.pid)
$stamp = $process.StartTime.ToUniversalTime().Ticks.ToString()
$element = [System.Windows.Automation.AutomationElement]
$byProcess = [System.Windows.Automation.PropertyCondition]::new($element::ProcessIdProperty,[int]$request.pid)
$windows = $element::RootElement.FindAll([System.Windows.Automation.TreeScope]::Children,$byProcess)
$matchesByTitle = @($windows | Where-Object { $_.Current.Name -ceq $request.caption })
if ($matchesByTitle.Count -ne 1) { throw 'Ambiguous window' }
$window = $matchesByTitle[0]
$handle = $window.Current.NativeWindowHandle.ToString()
if ($handle -eq '0') { throw 'Missing handle' }
if ($request.op -eq 'bind') {
  [Console]::WriteLine((@{stamp=$stamp;hwnd=$handle} | ConvertTo-Json -Compress))
  exit 0
}
if ($request.identity.stamp -cne $stamp -or $request.identity.hwnd -cne $handle) { throw 'Window changed' }
# Inspect focus at dispatch without activating a background application.
function Assert-GrantedWindow {
  if ($window.Current.IsOffscreen -or -not $window.Current.IsEnabled -or
      $window.Current.Name -cne $request.caption) { throw 'Window unavailable' }
  $current = $element::FocusedElement
  $tree = [System.Windows.Automation.TreeWalker]::RawViewWalker
  for ($i = 0; $i -lt 64 -and $null -ne $current; $i++) {
    if ($current.Current.ProcessId -ne $request.pid) { break }
    if ($current.Current.NativeWindowHandle.ToString() -ceq $handle) { return }
    $current = $tree.GetParent($current)
  }
  throw 'Window is not focused'
}
Assert-GrantedWindow
function Get-GrantedControl($record) {
  $condition = [System.Windows.Automation.PropertyCondition]::new($element::AutomationIdProperty,[string]$record.automationId)
  $controls = $window.FindAll([System.Windows.Automation.TreeScope]::Descendants,$condition)
  if ($controls.Count -ne 1 -or $controls[0].Current.ProcessId -ne $request.pid -or
       $controls[0].Current.IsOffscreen -or $controls[0].Current.IsPassword -or -not $controls[0].Current.IsEnabled) { throw 'Control denied' }
  return $controls[0]
}
if ($request.op -eq 'invoke' -or $request.op -eq 'set') {
  $control = Get-GrantedControl $request.control
  Assert-GrantedWindow
  if ($request.op -eq 'invoke') {
    $control.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
  } else {
    $control.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue([string]$request.value)
  }
  Start-Sleep -Milliseconds 100
  Assert-GrantedWindow
}
$lines = @([string]$request.caption)
foreach ($item in $request.allowed) {
  if ($item.mode -eq 'read') {
    $control = Get-GrantedControl $item
    $pattern = $null
    if ($control.TryGetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern,[ref]$pattern)) {
      $body = $pattern.Current.Value
    } else { $body = $control.Current.Name }
    $lines += $item.label + ' = ' + $body.Substring(0,[Math]::Min(500,$body.Length))
  }
}
Assert-GrantedWindow
[Console]::WriteLine((@{text=($lines -join [Environment]::NewLine)} | ConvertTo-Json -Compress))
