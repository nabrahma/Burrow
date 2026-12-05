# Loads the window's code - the real XAML, Dialog, Scan and Actions - without
# showing the window, and replaces Show-BurrowDialog with scripted answers, so a
# test can drive a whole delete the way a user would. Windows only (WPF).

. (Join-Path $PSScriptRoot 'TestSetup.ps1')
$script:SrcDir  = Join-Path (Split-Path -Parent $PSScriptRoot) 'src'
$script:AppRoot = Split-Path -Parent $PSScriptRoot
$script:White   = @()
$script:IsAdmin = $false

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
$main = Get-Content (Join-Path $SrcDir 'Burrow.ps1') -Raw
if (-not ('BurrowUi.TaskRow' -as [type])) {
    Add-Type ([regex]::Match($main, "(?s)Add-Type @'\r?\n(.*?)\r?\n'@").Groups[1].Value)
}
[xml]$xaml = Get-Content -LiteralPath (Join-Path $SrcDir 'Burrow.xaml') -Raw
$script:Window = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
$names = [regex]::Match($main, "foreach \(\`$n in ([^\)]+)\)").Groups[1].Value
foreach ($n in ([regex]::Matches($names, "'([A-Za-z0-9]+)'") | ForEach-Object { $_.Groups[1].Value })) {
    Set-Variable -Name $n -Value $Window.FindName($n) -Scope Script
}
foreach ($c in 'Rows:Row', 'ERows:ExploreRow', 'PRows:PurgeRow', 'FRows:FileRow', 'ARows:AppRow', 'HRows:HistoryRow', 'TRows:TaskRow') {
    $v, $t = $c -split ':'
    Set-Variable -Name $v -Scope Script -Value (New-Object "System.Collections.ObjectModel.ObservableCollection[BurrowUi.$t]")
}
function Update-DriveBar { }
function Update-Total { }
function Update-Busy { }
. (Join-Path $SrcDir 'Burrow.Dialog.ps1')
. (Join-Path $SrcDir 'Burrow.Scan.ps1')
. (Join-Path $SrcDir 'Burrow.Actions.ps1')
function Start-Scan { }
function Open-ExploreFolder { }

$script:Answers = New-Object System.Collections.Queue
$script:Asked = New-Object System.Collections.Generic.List[object]
function Show-BurrowDialog {
    param([string]$Title, [string]$Kicker, [string]$Message, [string[]]$List, [string[]]$Notes,
          [object[]]$Buttons, [string]$TypeWord, [string]$Tone, [int]$MaxList)
    $a = if ($script:Answers.Count) { $script:Answers.Dequeue() } else { 'cancel' }
    $script:Asked.Add([pscustomobject]@{ Kicker = $Kicker; Title = $Title; TypeWord = $TypeWord; Tone = $Tone
                                         List = @($List); Notes = @($Notes); Buttons = @($Buttons); Answer = $a })
    $a
}
# The answers the next dialogs get, in order. Anything unscripted is Cancel.
function Set-Answer {
    param([string[]]$Answer)
    $script:Answers.Clear(); $script:Asked.Clear()
    foreach ($a in $Answer) { $script:Answers.Enqueue($a) }
}
function New-PathItem {
    param([string]$Path)
    [pscustomobject]@{ Name = (Split-Path $Path -Leaf); Path = $Path; Bytes = [int64](Get-TreeBytes $Path) }
}
function Set-Mode {
    param([bool]$Recycle, [bool]$Dry = $false, [bool]$Fresh = $true)
    $ChkRecycle.IsChecked = $Recycle; $ChkDry.IsChecked = $Dry; $ChkFresh.IsChecked = $Fresh
}
