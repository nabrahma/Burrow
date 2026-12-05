<#
    Guardrails: what Burrow must never delete, whatever a target, a tick or a
    click says. Everything here is checked at the moment of deletion.

      1. CRITICAL LOCATIONS (Test-CriticalPath). Credentials and keys, password
         managers, wallets, mail, game saves, virtual disks, registry hives, and
         the Windows folders performance depends on. Refused outright - and so
         is any folder that contains one.
      2. SENSITIVE CONTENT (Find-SensitiveContent). For anything the USER picks
         (Explore, Big files, Purge, leftovers): a bounded scan for files that
         look irreplaceable - private keys, password vaults, wallets, mailboxes,
         virtual disks, Git repositories. Flagged for a second, explicit yes.
      3. CLOUD-SYNCED FOLDERS (Test-CloudSyncPath). Deleting inside OneDrive or
         Dropbox deletes it from every device. Flagged the same way.
      4. THE RECYCLE BIN PROMISE (Get-RecycleBinPolicy). Windows quietly deletes
         an item permanently when it is bigger than the bin, or when the drive
         has no bin at all. Burrow refuses to hand it over instead.

    Needs Burrow.Core.ps1.
#>

# ===================================================== CRITICAL LOCATIONS =====
# Scope 'Tree': the location, anything inside it and anything containing it.
# Scope 'Self': the location and anything containing it - but named things
# inside it may be cleaned (a browser profile's Cache folder, for example).
function Get-CriticalLocation {
    if ($script:CriticalCache) { return $script:CriticalCache }
    $U = $env:USERPROFILE; $L = $env:LOCALAPPDATA; $A = $env:APPDATA
    $PD = $env:ProgramData; $W = $env:SystemRoot; $SD = $env:SystemDrive

    $list = New-Object System.Collections.Generic.List[object]
    function Add-Critical {
        param([string]$Path, [string]$Name, [string]$Why, [string]$Scope = 'Tree', [string]$Group = 'data')
        if ([string]::IsNullOrWhiteSpace($Path)) { return }
        $list.Add([pscustomobject]@{ Path = $Path.TrimEnd('\').ToLower(); Name = $Name; Why = $Why; Scope = $Scope; Group = $Group })
    }

    $keys = 'Lost keys cannot be recovered, and every server or service that trusts them locks you out.'
    foreach ($p in "$U\.ssh", "$U\.gnupg", "$A\gnupg") { Add-Critical $p 'SSH / GPG keys' $keys -Group 'credentials' }
    foreach ($p in "$U\.aws", "$U\.azure", "$U\.kube", "$U\.config\gcloud", "$U\.docker", "$U\.config\gh",
                   "$U\.git-credentials", "$U\.netrc", "$U\_netrc", "$U\.npmrc", "$U\.pypirc", "$U\.terraform.d") {
        Add-Critical $p 'Developer credentials' 'Sign-ins and tokens for cloud, Git and package registries.' -Group 'credentials'
    }
    Add-Critical "$A\Microsoft\Protect" 'Windows data-protection keys' 'Without these, every password Windows and your browsers saved becomes unreadable for good.' -Group 'credentials'
    foreach ($p in "$A\Microsoft\Credentials", "$L\Microsoft\Credentials", "$L\Microsoft\Vault", "$A\Microsoft\Vault") {
        Add-Critical $p 'Windows Credential Manager' 'Saved passwords for networks, apps and websites.' -Group 'credentials'
    }
    foreach ($p in "$A\Microsoft\SystemCertificates", "$A\Microsoft\Crypto", "$PD\Microsoft\Crypto") {
        Add-Critical $p 'Certificates and private keys' 'Signing, encryption and sign-in certificates.' -Group 'credentials'
    }
    foreach ($p in "$A\KeePass", "$A\KeePassXC", "$A\Bitwarden", "$L\1Password", "$A\1Password", "$A\Dashlane", "$A\Enpass") {
        Add-Critical $p 'Password manager' 'Your password vault and its settings.' -Group 'credentials'
    }
    foreach ($p in "$A\Bitcoin", "$A\Electrum", "$A\Exodus", "$A\atomic", "$A\Ledger Live", "$A\Ethereum",
                   "$A\Litecoin", "$A\Dogecoin", "$A\Wasabi", "$U\Documents\Monero") {
        Add-Critical $p 'Crypto wallet' 'Deleting a wallet without its seed phrase loses the funds in it, permanently.' -Group 'credentials'
    }
    foreach ($p in "$A\Thunderbird", "$L\Microsoft\Outlook", "$U\Documents\Outlook Files") {
        Add-Critical $p 'Email' 'Mailboxes, contacts and calendars stored on this PC.'
    }
    foreach ($p in "$U\Saved Games", "$U\Documents\My Games") { Add-Critical $p 'Game saves' 'Progress that often exists nowhere else.' }
    Add-Critical "$U\NTUSER.DAT" 'Your registry hive' 'Your Windows profile itself. Deleting it breaks sign-in.' -Group 'system'
    Add-Critical "$L\Microsoft\Windows\UsrClass.dat" 'Your registry hive' 'Part of your Windows profile.' -Group 'system'

    # Virtual disks: a whole Linux install or VM in one file.
    $vm = 'A whole Linux install or virtual machine. Deleting it deletes everything inside.'
    foreach ($p in "$L\wsl", "$L\Docker\wsl", "$U\VirtualBox VMs", "$PD\Microsoft\Windows\Virtual Hard Disks") { Add-Critical $p 'Virtual disks' $vm }
    $lxss = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss'
    if (Test-Path $lxss) {
        foreach ($k in (Get-ChildItem $lxss -ErrorAction SilentlyContinue)) {
            $base = (Get-ItemProperty $k.PSPath -ErrorAction SilentlyContinue).BasePath
            if ($base) { Add-Critical ($base -replace '^\\\\\?\\', '') 'WSL Linux install' $vm }
        }
    }
    if (Test-Path -LiteralPath "$L\Packages") {
        Get-ChildItem -LiteralPath "$L\Packages" -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match '^(CanonicalGroupLimited|TheDebianProject|KaliLinux|46932SUSE|WhitewaterFoundry|AlmaLinux|OracleAmericaInc)' } |
            ForEach-Object { Add-Critical $_.FullName 'WSL Linux install' $vm }
    }

    # Performance and Windows itself. "Cleaners" that empty these make Windows slower.
    Add-Critical "$W\Prefetch" 'Windows Prefetch' 'Windows uses it to start your apps faster. Emptying it slows every launch until it is relearned.' -Group 'performance'
    Add-Critical "$PD\Microsoft\Search" 'Search index' 'Deleting it makes Windows re-index every file for hours, disk and CPU busy throughout.' -Group 'performance'
    foreach ($p in "$W\Fonts", "$L\Microsoft\Windows\Fonts") { Add-Critical $p 'Fonts' 'Installed fonts. Apps show the wrong text without them.' -Group 'performance' }
    Add-Critical "$W\SoftwareDistribution\DataStore" 'Windows Update database' 'The record of installed updates. Deleting it forces a full re-scan and can break updates.' -Group 'system'
    foreach ($p in "$W\System32", "$W\SysWOW64", "$W\WinSxS", "$W\Installer", "$W\assembly", "$W\Microsoft.NET", "$W\Boot",
                   "$SD\Recovery", "$SD\Boot", "$PD\Microsoft\Windows Defender") {
        Add-Critical $p 'Windows system files' 'Windows needs these to run, repair and update itself.' -Group 'system'
    }
    Add-Critical "$L\Microsoft\WindowsApps" 'App execution aliases' 'Deleting them breaks commands such as winget and python.' -Group 'system'

    # Browser profiles: only the cache folders inside them may go.
    $browser = 'Saved passwords, cookies, history and extensions. Only its cache folders may be cleaned.'
    foreach ($root in "$L\Google\Chrome\User Data", "$L\Microsoft\Edge\User Data", "$L\BraveSoftware\Brave-Browser\User Data",
                      "$L\Vivaldi\User Data", "$A\Opera Software") {
        Add-Critical $root 'Browser profiles' $browser -Scope 'Self'
        if (Test-Path -LiteralPath $root) {
            Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -eq 'Default' -or $_.Name -like 'Profile *' } |
                ForEach-Object {
                    Add-Critical $_.FullName 'Browser profile' $browser -Scope 'Self'
                    # Inside a profile, these hold what no re-download brings back:
                    # wallet extensions such as MetaMask keep their vault here.
                    foreach ($sub in 'Local Extension Settings', 'Sync Extension Settings', 'IndexedDB', 'Local Storage') {
                        Add-Critical (Join-Path $_.FullName $sub) 'Browser extension and site data' 'Where wallet extensions such as MetaMask keep their vaults, and sites keep data that cannot be downloaded again.' -Group 'credentials'
                    }
                }
        }
    }
    Add-Critical "$A\Mozilla\Firefox\Profiles" 'Firefox profiles' $browser

    foreach ($c in Get-CloudSyncRoot) {
        Add-Critical $c.Path "$($c.Name) folder" 'Deleting the whole synced folder deletes it from the cloud and every other device.' -Scope 'Self'
    }

    $script:CriticalCache = $list.ToArray()
    $script:CriticalCache
}

<#
    The critical location that deleting Path would harm, or $null. Path harms a
    location when it IS the location, CONTAINS it, or (for 'Tree' scope) sits
    inside it.
#>
function Test-CriticalPath {
    param([string]$Path, [object[]]$List = (Get-CriticalLocation))
    if ([string]::IsNullOrWhiteSpace($Path)) { return $null }
    $p = $Path.TrimEnd('\').ToLower()
    foreach ($c in $List) {
        if ($p -eq $c.Path) { return $c }
        if ($c.Path.StartsWith("$p\")) { return $c }
        if ($c.Scope -eq 'Tree' -and $p.StartsWith("$($c.Path)\")) { return $c }
    }
    $null
}

# ======================================================= CLOUD-SYNCED ROOTS ===
function Get-CloudSyncRoot {
    $out = New-Object System.Collections.Generic.List[object]
    foreach ($v in 'OneDrive', 'OneDriveConsumer', 'OneDriveCommercial') {
        $p = [Environment]::GetEnvironmentVariable($v)
        if ($p -and (Test-Path -LiteralPath $p)) { $out.Add([pscustomobject]@{ Name = 'OneDrive'; Path = $p.TrimEnd('\') }) }
    }
    foreach ($info in "$env:LOCALAPPDATA\Dropbox\info.json", "$env:APPDATA\Dropbox\info.json") {
        if (-not (Test-Path -LiteralPath $info)) { continue }
        try {
            $j = Get-Content -LiteralPath $info -Raw | ConvertFrom-Json
            foreach ($acct in $j.PSObject.Properties) {
                if ($acct.Value.path) { $out.Add([pscustomobject]@{ Name = 'Dropbox'; Path = "$($acct.Value.path)".TrimEnd('\') }) }
            }
        } catch { }
    }
    foreach ($pair in @(@('Google Drive', "$env:USERPROFILE\Google Drive"), @('iCloud Drive', "$env:USERPROFILE\iCloudDrive"),
                        @('Box', "$env:USERPROFILE\Box"), @('MEGA', "$env:USERPROFILE\MEGA"))) {
        if (Test-Path -LiteralPath $pair[1]) { $out.Add([pscustomobject]@{ Name = $pair[0]; Path = $pair[1] }) }
    }
    try {
        Get-CimInstance Win32_LogicalDisk -ErrorAction Stop | Where-Object { $_.VolumeName -eq 'Google Drive' } |
            ForEach-Object { $out.Add([pscustomobject]@{ Name = 'Google Drive'; Path = "$($_.DeviceID)" }) }
    } catch { }
    @($out | Sort-Object Path -Unique)
}

function Test-CloudSyncPath {
    param([string]$Path, [object[]]$Roots = $script:CloudRoots)
    if ($null -eq $Roots) { $script:CloudRoots = @(Get-CloudSyncRoot); $Roots = $script:CloudRoots }
    $p = $Path.TrimEnd('\').ToLower()
    foreach ($r in $Roots) {
        $rp = $r.Path.TrimEnd('\').ToLower()
        if ($p -eq $rp -or $p.StartsWith("$rp\")) { return $r }
    }
    $null
}

# ======================================================= SENSITIVE CONTENT ====
# Matched on file NAME, so the scan never opens a file - except keys, whose
# header is read: a .pem holding only a public certificate is not a secret.
$script:SensitiveExact = @{
    'wallet.dat' = 'crypto wallet'; '.env' = 'environment file - often holds API keys'
    '.git-credentials' = 'saved Git passwords'; '.netrc' = 'saved logins'; '_netrc' = 'saved logins'
    'credentials' = 'saved credentials'; 'credentials.json' = 'saved credentials'
    'login data' = 'browser saved passwords'; 'login data for account' = 'browser saved passwords'
    'local state' = 'browser encryption key'; 'logins.json' = 'Firefox saved passwords'; 'key4.db' = 'Firefox password key'
}
$script:SensitiveExtension = @{
    '.kdbx' = 'KeePass password vault'; '.kdb' = 'KeePass password vault'; '.1pux' = '1Password export'
    '.opvault' = '1Password vault'; '.agilekeychain' = '1Password vault'; '.wallet' = 'crypto wallet'
    '.pfx' = 'certificate with private key'; '.p12' = 'certificate with private key'
    '.jks' = 'signing keystore - lose it and you can never update your app'; '.keystore' = 'signing keystore - lose it and you can never update your app'
    '.ppk' = 'PuTTY private key'; '.gpg' = 'encrypted file or key'; '.pgp' = 'encrypted file or key'; '.ovpn' = 'VPN profile'
    '.tfstate' = 'Terraform state'; '.pst' = 'Outlook mailbox'; '.ost' = 'Outlook mailbox'; '.mbox' = 'mailbox'
    '.vhdx' = 'virtual disk'; '.vhd' = 'virtual disk'; '.vmdk' = 'virtual disk'; '.vdi' = 'virtual disk'; '.qcow2' = 'virtual disk'
    '.mdf' = 'database file'; '.ldf' = 'database log'; '.ibd' = 'MySQL table'; '.accdb' = 'Access database'; '.mdb' = 'Access database'
}
$script:SensitiveProbe = @{ '.pem' = 'private key'; '.key' = 'private key' }   # only if the file says PRIVATE KEY
$script:SensitivePrefix = @(
    @('id_rsa', 'SSH private key'), @('id_dsa', 'SSH private key'), @('id_ecdsa', 'SSH private key'),
    @('id_ed25519', 'SSH private key'), @('utc--', 'Ethereum keystore'), @('.env.', 'environment file - often holds API keys')
)
$script:SensitiveNotReally = @('.env.example', '.env.sample', '.env.template', '.env.dist', 'id_rsa.pub', 'id_ed25519.pub', 'id_ecdsa.pub', 'id_dsa.pub')
$script:SensitiveDirs = @{ '.git' = 'Git repository - may hold commits that were never pushed'; '.svn' = 'Subversion working copy'; '.hg' = 'Mercurial repository' }

# Why a single file looks irreplaceable, or $null.
function Test-SensitiveFile {
    param([string]$Path)
    $name = [IO.Path]::GetFileName($Path).ToLower()
    if ($script:SensitiveNotReally -contains $name) { return $null }
    if ($script:SensitiveExact.ContainsKey($name)) { return $script:SensitiveExact[$name] }
    $ext = [IO.Path]::GetExtension($name)
    if ($ext -and $script:SensitiveExtension.ContainsKey($ext)) { return $script:SensitiveExtension[$ext] }
    foreach ($pr in $script:SensitivePrefix) { if ($name.StartsWith($pr[0])) { return $pr[1] } }
    if ($ext -and $script:SensitiveProbe.ContainsKey($ext)) {
        try {
            $fs = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
            try { $buf = New-Object byte[] 4096; $n = $fs.Read($buf, 0, 4096) } finally { $fs.Close() }
            if ([Text.Encoding]::ASCII.GetString($buf, 0, $n) -match 'PRIVATE KEY') { return $script:SensitiveProbe[$ext] }
        } catch { }
    }
    $null
}

<#
    Walks Path (a file or a folder) looking for anything that looks
    irreplaceable. Bounded, because it runs before a delete the user is waiting
    on: past MaxEntries it stops and says so (Truncated), rather than pretending
    the rest was checked. Dependency folders are skipped: node_modules ships
    test certificates by the thousand, and they are not anyone's keys.
#>
function Find-SensitiveContent {
    param([string]$Path, [int]$MaxEntries = 40000, [int]$MaxDepth = 12, [int]$MaxHits = 30)
    $res = [pscustomobject]@{ Hits = New-Object System.Collections.Generic.List[object]; Truncated = $false; Scanned = 0 }
    if ([IO.File]::Exists($Path)) {
        $why = Test-SensitiveFile $Path
        if ($why) { $res.Hits.Add([pscustomobject]@{ Path = $Path; Why = $why }) }
        $res.Scanned = 1
        return $res
    }
    if (-not [IO.Directory]::Exists($Path)) { return $res }
    $skip = @('node_modules', '.venv', 'venv', 'site-packages', '__pycache__', '.gradle', '.m2', '.nuget', '.cargo')
    $stack = New-Object System.Collections.Generic.Stack[object]
    $stack.Push(@{ P = $Path; D = 0 })
    while ($stack.Count) {
        $cur = $stack.Pop()
        $di = $null
        try { $di = [IO.DirectoryInfo]::new($cur.P) } catch { continue }
        try {
            foreach ($e in $di.EnumerateFileSystemInfos()) {
                if (++$res.Scanned -gt $MaxEntries) { $res.Truncated = $true; return $res }
                $lname = $e.Name.ToLower()
                if ($e.Attributes -band [IO.FileAttributes]::Directory) {
                    if ($e.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
                    if ($script:SensitiveDirs.ContainsKey($lname)) {
                        $res.Hits.Add([pscustomobject]@{ Path = $e.FullName; Why = $script:SensitiveDirs[$lname] })
                        if ($res.Hits.Count -ge $MaxHits) { $res.Truncated = $true; return $res }
                        continue
                    }
                    if ($skip -contains $lname) { continue }
                    if ($cur.D -lt $MaxDepth) { $stack.Push(@{ P = $e.FullName; D = $cur.D + 1 }) }
                    continue
                }
                $why = Test-SensitiveFile $e.FullName
                if ($why) {
                    $res.Hits.Add([pscustomobject]@{ Path = $e.FullName; Why = $why })
                    if ($res.Hits.Count -ge $MaxHits) { $res.Truncated = $true; return $res }
                }
            }
        } catch { }
    }
    $res
}

# ===================================================== RECYCLE BIN POLICY =====
$script:BinPolicyCache = @{}

<#
    Whether the drive holding Path has a Recycle Bin, and how big an item it
    can take. SHFileOperation, asked to recycle something the bin cannot hold,
    deletes it permanently - and with the no-confirmation flag Burrow must use,
    it does not ask first. So the check has to happen here.
#>
function Get-RecycleBinPolicy {
    param([string]$Path)
    $root = [IO.Path]::GetPathRoot($Path)
    $none = { param($d, $why) [pscustomobject]@{ Drive = $d; Enabled = $false; MaxBytes = [int64]0; Why = $why } }
    if (-not $root) { return (& $none '' 'not a local path') }
    if ($root.StartsWith('\\')) { return (& $none $root 'a network share has no Recycle Bin') }
    $letter = $root.Substring(0, 2).ToUpper()
    if ($script:BinPolicyCache.ContainsKey($letter)) { return $script:BinPolicyCache[$letter] }

    $policy = $null
    try {
        $nr = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer' -ErrorAction SilentlyContinue).NoRecycleFiles
        if ($nr -eq 1) { $policy = & $none $letter 'the Recycle Bin is turned off by policy' }
        if (-not $policy) {
            $vol = Get-CimInstance Win32_Volume -Filter "DriveLetter='$letter'" -ErrorAction Stop | Select-Object -First 1
            if (-not $vol) { $policy = & $none $letter 'unknown drive' }
            elseif ($vol.DriveType -ne 3) { $policy = & $none $letter 'a removable drive has no Recycle Bin' }
            else {
                $guid = [regex]::Match("$($vol.DeviceID)", '\{[0-9a-fA-F-]+\}').Value
                $key = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\BitBucket\Volume\$guid"
                $p = if ($guid -and (Test-Path $key)) { Get-ItemProperty $key -ErrorAction SilentlyContinue } else { $null }
                if ($p -and $p.NukeOnDelete -eq 1) { $policy = & $none $letter "the Recycle Bin is turned off for $letter" }
                else {
                    # No per-drive setting yet: Windows' default is about 5% of the
                    # drive. Assume that - being wrong on the small side only
                    # refuses an item, it never loses one.
                    $max = if ($p -and $p.MaxCapacity) { [int64]$p.MaxCapacity * 1MB } else { [int64]($vol.Capacity * 0.05) }
                    $policy = [pscustomobject]@{ Drive = $letter; Enabled = $true; MaxBytes = $max; Why = '' }
                }
            }
        }
    } catch { $policy = & $none $letter "could not read the Recycle Bin settings: $($_.Exception.Message)" }
    $script:BinPolicyCache[$letter] = $policy
    $policy
}

# $null when Bytes can safely go to the bin, otherwise the reason it cannot.
function Test-RecycleRefusal {
    param([int64]$Bytes, $Policy)
    if (-not $Policy.Enabled) { return $Policy.Why }
    if ($Bytes -gt $Policy.MaxBytes) {
        return "too big for the Recycle Bin ($(Format-Size $Bytes) > $(Format-Size $Policy.MaxBytes) on $($Policy.Drive))"
    }
    $null
}
