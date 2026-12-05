<#
    Burrow's dialogs. Drawn inside the main window (the Modal layer in
    Burrow.xaml) rather than as a MessageBox, so they match the app, can carry
    a list and notes, can demand a typed word, and appear in screenshots.

    Safe by default:
      - Enter presses the button marked Default, and the Default button is
        always the one that changes nothing.
      - Escape, and closing the window, answer with the button marked Cancel.
      - A button marked Typed stays disabled until TypeWord is typed - and
        Enter in that box does nothing, so it is never pressed by reflex.

    Show-BurrowDialog blocks like MessageBox did (a nested dispatcher frame), so
    callers read straight down: ask, then act on the answer.
#>

$script:ModalFrame  = $null
$script:ModalResult = $null
$script:ModalCancel = 'cancel'
$script:ModalGated  = @()
$script:ModalWord   = $null
$script:ShotModal   = $false
$script:ShotCloseAfterModal = $false

<#
    Buttons: hashtables with Id, Text, and optionally Kind (Primary = magenta,
    Blue = cobalt), Default, Cancel and Typed. Returns the Id of the button
    pressed, or the Cancel button's Id.
#>
function Show-BurrowDialog {
    param(
        [string]$Title,
        [string]$Kicker = 'BURROW',
        [string]$Message = '',
        [string[]]$List = @(),
        [string[]]$Notes = @(),
        [object[]]$Buttons = @(@{ Id = 'ok'; Text = 'OK'; Kind = 'Blue'; Default = $true; Cancel = $true }),
        [string]$TypeWord,
        [ValidateSet('Normal', 'Danger')][string]$Tone = 'Normal',
        [int]$MaxList = 40
    )
    if ($script:ModalFrame) {
        Write-BurrowLog "dialog '$Title' asked for while another is open - answered cancel" 'WARN'
        return 'cancel'
    }

    $ModalKicker.Text  = $Kicker.ToUpper()
    $ModalTitle.Text   = $Title
    $ModalMessage.Text = $Message
    $ModalMessage.Visibility = if ($Message) { 'Visible' } else { 'Collapsed' }

    $lines = @($List | Where-Object { $null -ne $_ })
    if ($lines.Count -gt $MaxList) { $lines = @($lines | Select-Object -First $MaxList) + "... and $($lines.Count - $MaxList) more" }
    $ModalList.Text = $lines -join "`n"
    $ModalListBox.Visibility = if ($lines.Count) { 'Visible' } else { 'Collapsed' }

    $n = @($Notes | Where-Object { $_ })
    $ModalNotes.ItemsSource = $n
    $ModalNotes.Visibility = if ($n.Count) { 'Visible' } else { 'Collapsed' }

    $ModalBand.Background = if ($Tone -eq 'Danger') { $Window.FindResource('Magenta') } else { $Window.FindResource('StampBg') }

    $script:ModalWord = $TypeWord
    $ModalTyped.Text = ''
    $ModalTypeBox.Visibility = if ($TypeWord) { 'Visible' } else { 'Collapsed' }
    $ModalTypeHint.Text = "TYPE $TypeWord TO UNLOCK THE MAGENTA BUTTON"

    $ModalButtons.Children.Clear()
    $script:ModalGated = @(); $script:ModalCancel = 'cancel'
    $focus = $null
    foreach ($b in $Buttons) {
        $btn = New-Object Windows.Controls.Button
        $btn.Content = $b.Text; $btn.Tag = $b.Id
        $btn.Margin = New-Object Windows.Thickness 8, 0, 0, 0
        switch ($b.Kind) {
            'Primary' { $btn.Style = $Window.FindResource('Primary') }
            'Blue'    { $btn.Style = $Window.FindResource('Blue') }
        }
        if ($b.Typed -and $TypeWord) { $btn.IsEnabled = $false; $script:ModalGated += $btn }
        if ($b.Default) { $focus = $btn }
        if ($b.Cancel) { $script:ModalCancel = $b.Id }
        $btn.Add_Click({ param($s, $e) Close-BurrowDialog $s.Tag })
        [void]$ModalButtons.Children.Add($btn)
    }

    $Main.IsEnabled = $false
    $ModalCard.MaxHeight = [math]::Max(320, $Window.ActualHeight - 120)
    $Modal.Visibility = 'Visible'
    $Modal.UpdateLayout()
    if ($TypeWord) { [void]$ModalTyped.Focus() } elseif ($focus) { [void]$focus.Focus() }

    $script:ModalResult = $null
    $script:ModalFrame = New-Object Windows.Threading.DispatcherFrame
    if ($script:ShotModal) { Start-ModalScreenshot }
    [Windows.Threading.Dispatcher]::PushFrame($script:ModalFrame)
    $script:ModalFrame = $null

    $Modal.Visibility = 'Collapsed'
    $Main.IsEnabled = $true
    $answer = if ($script:ModalResult) { $script:ModalResult } else { $script:ModalCancel }
    Write-BurrowLog "dialog '$Title' -> $answer"
    if ($script:ShotCloseAfterModal) { $Window.Close() }
    $answer
}

function Close-BurrowDialog {
    param([string]$Id)
    if (-not $script:ModalFrame) { return }
    $script:ModalResult = $Id
    $script:ModalFrame.Continue = $false
}

# -Screenshot -ScreenshotConfirm: capture the dialog, then answer Cancel.
function Start-ModalScreenshot {
    $script:ModalShotTimer = New-Object System.Windows.Threading.DispatcherTimer
    $script:ModalShotTimer.Interval = [TimeSpan]::FromMilliseconds(1200)
    $script:ModalShotTimer.Add_Tick({
        $script:ModalShotTimer.Stop()
        try { Save-WindowImage $script:ScreenshotPath; Write-BurrowLog "screenshot saved: $script:ScreenshotPath" }
        catch { Write-BurrowLog "screenshot failed: $_" 'ERROR' }
        $script:ShotModal = $false
        $script:ShotCloseAfterModal = $true
        Close-BurrowDialog 'cancel'
    })
    $script:ModalShotTimer.Start()
}

$ModalTyped.Add_TextChanged({
    $ok = [bool]$script:ModalWord -and ($ModalTyped.Text.Trim() -eq $script:ModalWord)
    foreach ($b in $script:ModalGated) { $b.IsEnabled = $ok }
})
$Modal.Add_PreviewKeyDown({
    param($s, $e)
    if ($e.Key -eq 'Escape') { Close-BurrowDialog $script:ModalCancel; $e.Handled = $true }
    # Typing the word is deliberate; pressing Enter after it should not be.
    elseif ($e.Key -eq 'Return' -and $ModalTyped.IsKeyboardFocused) { $e.Handled = $true }
})
