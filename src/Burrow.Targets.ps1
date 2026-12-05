<#
    Cache targets for Burrow's Clean tab.

    Risk drives BOTH the hover text and the "Select safe" preset, so the two can
    never disagree about what is safe:
      safe    - rebuilds quickly and invisibly
      slow    - correct to delete, but you pay real time or bandwidth to get it back
      stutter - degrades how something *feels* until it warms back up
      blocked - listed for awareness, never cleanable from here
      manual  - Burrow will not delete it, but tells you how to reclaim it yourself

    Kind:
      Contents     - empty the folder(s) in Path, keep the folders themselves
      Command      - run the vendor's own clean command (Cmd), then sweep Sweep
      ProfileCache - only the cache folders inside each Chromium profile
      Items        - remove whole items found by Resolver (a function name, given Path)
      DriverStore  - superseded driver packages, removed through pnputil
      RecycleBin   - empty the Recycle Bin
      Info         - shown and sized, never deleted (Risk 'blocked' or 'manual')

    Optional fields:
      Admin=$true        - needs an elevated Burrow
      Closed=@('proc')   - skipped at clean time while any of these processes run
      Resolver='Name'    - function returning the paths to size (and, for Items, remove)

    Adding a target? Read CONTRIBUTING.md first. Every target needs honest What and
    Impact text: the hover card is the only thing standing between a user and a
    mistake.

    Needs Burrow.Core.ps1, and Burrow.Drivers.ps1 for the DriverStore target.
#>

function Get-Targets {
    $L  = $env:LOCALAPPDATA; $A = $env:APPDATA; $U = $env:USERPROFILE
    $PD = $env:ProgramData;  $W = $env:SystemRoot; $SD = $env:SystemDrive

    @(
        @{ Cat='Package managers'; Name='npm cache'; Kind='Command'; Risk='safe'; Path=@("$L\npm-cache")
           Cmd={ npm cache clean --force }; Note='Re-downloaded on next npm install'
           # `npm cache clean` only knows about _cacache. _npx is a separate cache
           # it never touches, and it can be the bulk of the folder.
           Sweep=@("$L\npm-cache\_cacache", "$L\npm-cache\_npx")
           What='Tarballs npm keeps so repeat installs skip the network.'
           Impact='Your next npm install in each project downloads again. Nothing breaks. Needs internet.' }
        @{ Cat='Package managers'; Name='pnpm store'; Kind='Command'; Risk='safe'; Path=@("$L\pnpm")
           Cmd={ pnpm store prune }; Note='Re-downloaded on next pnpm install'
           What='pnpm content-addressable package store.'
           Impact='Prune only drops packages no project references. Existing node_modules keep working.' }
        @{ Cat='Package managers'; Name='Yarn cache'; Kind='Contents'; Risk='safe'; Path=@("$L\Yarn\Cache")
           Note='Re-downloaded on next yarn install'
           What='Yarn package cache.'; Impact='Next yarn install re-downloads. Needs internet.' }
        @{ Cat='Package managers'; Name='Bun cache'; Kind='Contents'; Risk='safe'; Path=@("$U\.bun\install\cache")
           Note='Re-downloaded on next bun install'
           What='Packages Bun keeps so repeat installs skip the network.'
           Impact='Next bun install downloads again. Needs internet.' }
        @{ Cat='Package managers'; Name='NuGet packages'; Kind='Contents'; Risk='slow'; Path=@("$U\.nuget\packages")
           Note='Re-downloaded on next restore'
           What='Every NuGet package every .NET project on this machine has restored.'
           Impact='EVERY .NET project re-restores on next build. OFFLINE BUILDS WILL FAIL until you are back online.' }
        @{ Cat='Package managers'; Name='Gradle caches'; Kind='Contents'; Risk='slow'; Path=@("$U\.gradle\caches")
           Note='Re-downloaded on next Gradle build'
           What='Gradle dependency and build cache for Java/Android.'
           Impact='Next Gradle build re-downloads every dependency. Expect a long first build.' }
        @{ Cat='Package managers'; Name='Maven repository'; Kind='Contents'; Risk='slow'; Path=@("$U\.m2\repository")
           Note='Re-downloaded on next Maven build'
           What='Local Maven repository.'
           Impact='Every Maven project re-downloads its dependency tree. Offline builds fail until restored.' }
        @{ Cat='Package managers'; Name='pip cache'; Kind='Contents'; Risk='safe'; Path=@("$L\pip\Cache")
           Note='Re-downloaded on next pip install'
           What='Wheels pip caches to avoid re-downloading.'
           Impact='Next pip install fetches again. Installed packages are untouched.' }
        @{ Cat='Package managers'; Name='uv cache'; Kind='Contents'; Risk='safe'; Path=@("$L\uv\cache")
           Note='Re-downloaded on next uv sync / uv pip install'
           What='Wheels and built packages cached by the uv Python package manager.'
           Impact='Next uv install downloads again. Existing virtual environments keep working: their files are separate copies or hard links, and a hard link outlives the cache entry. Python versions uv installed live elsewhere and are not touched.' }
        @{ Cat='Package managers'; Name='Cargo registry'; Kind='Contents'; Risk='slow'; Path=@("$U\.cargo\registry")
           Note='Re-downloaded on next cargo build'
           What='Rust crate sources and registry index.'
           Impact='Next cargo build re-downloads everything. Slow first build; offline builds fail.' }
        @{ Cat='Package managers'; Name='Composer cache'; Kind='Contents'; Risk='safe'; Path=@("$L\Composer")
           Note='Re-downloaded on next composer install'
           What='PHP Composer download cache.'; Impact='Next composer install fetches again.' }
        @{ Cat='Package managers'; Name='Dart / Flutter pub'; Kind='Contents'; Risk='slow'; Path=@("$L\Pub\Cache")
           Note='Re-downloaded on next pub get'
           What='Dart/Flutter package cache.'
           Impact='Every Flutter project re-runs pub get. Flutter may re-fetch its own packages first.' }

        @{ Cat='Build caches'; Name='Go build + modules'; Kind='Command'; Risk='slow'
           Path=@("$U\go\pkg\mod", "$L\go-build"); Cmd={ go clean -cache; go clean -modcache }
           Note='Re-downloaded on next go build - slow to rebuild'
           What='Compiled Go build artifacts plus every downloaded module.'
           Impact='Next go build re-downloads all modules AND recompiles from scratch. Needs internet.' }
        @{ Cat='Build caches'; Name='.NET / dotnet cache'; Kind='Contents'; Risk='safe'
           Path=@("$L\Temp\NuGetScratch","$U\.dotnet\optimizationdata")
           Note='Rebuilt by the SDK'
           What='Scratch space and startup optimization data for the .NET SDK.'
           Impact='SDK regenerates it. First dotnet command may be marginally slower.' }
        @{ Cat='Build caches'; Name='Old Playwright browsers'; Kind='Items'; Risk='slow'
           Path=@("$L\ms-playwright"); Resolver='Get-StalePlaywrightBuild'
           Note='Older browser builds - the newest of each browser is kept'
           What='Playwright downloads a fresh Chromium / Firefox / WebKit build with each release and never removes the old ones. Only builds that have a NEWER revision of the same browser beside them are listed.'
           Impact='Projects on your current Playwright version are unaffected. A project still pinned to an OLDER Playwright release will ask you to run "npx playwright install" again, which downloads that browser (150-450 MB).' }
        @{ Cat='Build caches'; Name='Puppeteer browsers'; Kind='Contents'; Risk='slow'
           Path=@("$L\puppeteer","$U\.cache\puppeteer")
           Note='Re-downloaded on next run'
           What='Chromium builds downloaded by Puppeteer.'
           Impact='Puppeteer scripts fail until the browser is re-downloaded on next run.' }
        @{ Cat='Build caches'; Name='Hugging Face models'; Kind='Contents'; Risk='slow'; Path=@("$U\.cache\huggingface\hub")
           Note='Re-downloaded on next model load - often many GB'
           What='Model weights and datasets downloaded by transformers, diffusers and huggingface_hub.'
           Impact='The next script that loads each model downloads it again - often several GB per model. Offline runs fail until then.' }
        @{ Cat='Build caches'; Name='Electron builder'; Kind='Contents'; Risk='safe'
           Path=@("$L\electron","$L\electron-builder")
           Note='Re-downloaded on next build'
           What='Electron binaries and packaging tools cached for app builds.'
           Impact='Next Electron build re-downloads the runtime.' }
        @{ Cat='Build caches'; Name='Android / Gradle build'; Kind='Contents'; Risk='safe'
           Path=@("$L\Android\Sdk\.temp","$U\.android\cache")
           Note='Rebuilt by Android Studio'
           What='Temporary SDK download scratch space.'
           Impact='Android Studio recreates it. Your SDK, AVDs and projects are untouched.' }

        @{ Cat='IDE caches'; Name='VS Code C/C++ IntelliSense'; Kind='Contents'; Risk='safe'
           Path=@("$L\Microsoft\vscode-cpptools")
           Note='Rebuilds on next C/C++ file open - often the single biggest one'
           What='Precompiled headers (.ipch) and the symbol browse database.'
           Impact='IntelliSense re-indexes next time you open a C/C++ project. Slow once, then normal. No source touched.' }
        @{ Cat='IDE caches'; Name='VS Code cached data'; Kind='Contents'; Risk='safe'
           Path=@("$A\Code\CachedData","$A\Code\Cache","$A\Code\Code Cache","$A\Code\logs")
           Note='Rebuilds on next launch'
           What='Compiled JS caches and logs for VS Code itself.'
           Impact='First launch is a second or two slower. Settings, extensions and projects untouched.' }
        @{ Cat='IDE caches'; Name='Cursor cached data'; Kind='Contents'; Risk='safe'
           Path=@("$A\Cursor\CachedData","$A\Cursor\Cache","$A\Cursor\Code Cache","$A\Cursor\logs")
           Note='Rebuilds on next launch'
           What='Same as VS Code, for Cursor.'
           Impact='First launch slightly slower. Settings and projects untouched.' }
        @{ Cat='IDE caches'; Name='VS Code / Cursor old extensions'; Kind='Items'; Risk='safe'
           Path=@("$U\.vscode\extensions","$U\.vscode-insiders\extensions","$U\.cursor\extensions")
           Resolver='Get-StaleEditorExtension'; Closed=@('Code','Code - Insiders','Cursor')
           Note='Replaced versions and broken installs - close the editor first'
           What='Two kinds of dead weight in the extensions folder: old versions the editor already marked obsolete (in its .obsolete file) but never managed to delete, and hidden .<guid> folders left behind when an install or update was interrupted. Anything the editor still lists in extensions.json is never included.'
           Impact='Nothing you use changes - the current version of every extension stays. Close every editor window first: a window that has not reloaded since an update may still be running the old copy. Burrow skips this item while the editor is open.' }
        @{ Cat='IDE caches'; Name='VS Code / Cursor extension downloads'; Kind='Contents'; Risk='safe'
           Path=@("$A\Code\CachedExtensionVSIXs","$A\Code - Insiders\CachedExtensionVSIXs","$A\Cursor\CachedExtensionVSIXs")
           Note='Downloaded .vsix packages that are already installed'
           What='A copy of every extension package the editor downloaded, kept after installing it.'
           Impact='Nothing. Installed extensions are untouched; reinstalling one simply downloads it again.' }
        @{ Cat='IDE caches'; Name='JetBrains caches'; Kind='Contents'; Risk='slow'; Path=@("$L\JetBrains")
           Note='Rebuilds on next launch - first index will be slow'
           What='Indexes and local history for IntelliJ, PyCharm, WebStorm and friends.'
           Impact='Every JetBrains IDE re-indexes every project, minutes each. LOCAL HISTORY IS LOST.' }
        @{ Cat='IDE caches'; Name='Visual Studio temp'; Kind='Contents'; Risk='safe'
           Path=@("$L\Microsoft\VisualStudio\Packages\_Instances","$L\Microsoft\VSApplicationInsights")
           Note='Rebuilt by Visual Studio'
           What='Instance metadata and telemetry scratch for Visual Studio.'
           Impact='Visual Studio regenerates on next launch.' }
        @{ Cat='IDE caches'; Name='Unity / Unreal DDC'; Kind='Contents'; Risk='slow'
           Path=@("$L\Unity\cache","$L\UnrealEngine\Common\DerivedDataCache")
           Note='Rebuilt on next project open - slow'
           What='Derived data: imported assets, compiled shaders, cooked content.'
           Impact='Next project open re-imports EVERYTHING. Large projects: tens of minutes to hours.' }

        @{ Cat='Browsers'; Name='Chrome cache (all profiles)'; Kind='ProfileCache'; Risk='safe'
           Path=@("$L\Google\Chrome\User Data"); Note='Rebuilds as you browse - does not touch logins'
           What='Only the Cache, Code Cache, GPUCache, Service Worker and shader folders inside each profile.'
           Impact='Sites reload from the network once. You stay signed in: passwords, cookies, history, bookmarks and extensions live in different files and are NOT touched.' }
        @{ Cat='Browsers'; Name='Edge cache (all profiles)'; Kind='ProfileCache'; Risk='safe'
           Path=@("$L\Microsoft\Edge\User Data"); Note='Rebuilds as you browse - does not touch logins'
           What='Same cache folders, for Edge.'
           Impact='Sites reload once. Logins, history and bookmarks untouched.' }
        @{ Cat='Browsers'; Name='Brave cache (all profiles)'; Kind='ProfileCache'; Risk='safe'
           Path=@("$L\BraveSoftware\Brave-Browser\User Data"); Note='Rebuilds as you browse - does not touch logins'
           What='Same cache folders, for Brave.'
           Impact='Sites reload once. Logins, history and bookmarks untouched.' }

        @{ Cat='App caches'; Name='Discord cache'; Kind='Contents'; Risk='safe'
           Path=@("$A\discord\Cache","$A\discord\Code Cache","$A\discord\GPUCache")
           Note='Rebuilds as you use Discord - does not sign you out'
           What='Images, media and compiled scripts Discord caches as you scroll.'
           Impact='Discord re-downloads avatars and images as you view them. You stay signed in. Quit Discord first or most files will be locked.' }
        @{ Cat='App caches'; Name='Slack cache'; Kind='Contents'; Risk='safe'
           Path=@("$A\Slack\Cache","$A\Slack\Code Cache","$A\Slack\GPUCache","$A\Slack\Service Worker\CacheStorage")
           Note='Rebuilds as you use Slack - does not sign you out'
           What='Images, files previews and compiled scripts Slack caches.'
           Impact='Slack re-downloads images as you view them. You stay signed in. Quit Slack first or most files will be locked.' }

        @{ Cat='GPU shader caches'; Name='NVIDIA DX shader cache'; Kind='Contents'; Risk='stutter'; Path=@("$L\NVIDIA\DXCache")
           Note='STUTTER: games recompile shaders for a while after this'
           What='DirectX shaders your GPU driver already compiled for your games.'
           Impact='GAMES WILL STUTTER. Every shader recompiles the first time it is needed again, so you get hitching during play until the cache refills over several sessions. To stop it growing back past a size you choose: NVIDIA Control Panel > Manage 3D settings > Shader Cache Size.' }
        @{ Cat='GPU shader caches'; Name='NVIDIA GL shader cache'; Kind='Contents'; Risk='stutter'; Path=@("$L\NVIDIA\GLCache")
           Note='STUTTER: games recompile shaders for a while after this'
           What='OpenGL/Vulkan shader cache.'; Impact='GAMES WILL STUTTER while shaders recompile.' }
        @{ Cat='GPU shader caches'; Name='DirectX shader cache'; Kind='Contents'; Risk='stutter'; Path=@("$L\D3DSCache")
           Note='STUTTER: games recompile shaders for a while after this'
           What='Windows own DirectX shader cache.'
           Impact='GAMES WILL STUTTER on first run of each title until shaders recompile.' }
        @{ Cat='GPU shader caches'; Name='AMD shader cache'; Kind='Contents'; Risk='stutter'; Path=@("$L\AMD\DxCache","$L\AMD\GLCache")
           Note='STUTTER: games recompile shaders for a while after this'
           What='AMD driver shader cache.'; Impact='GAMES WILL STUTTER while shaders recompile.' }

        @{ Cat='Installer leftovers'; Name='NVIDIA driver downloads'; Kind='Contents'; Risk='safe'
           Path=@("$PD\NVIDIA Corporation\Downloader")
           Note='Drivers already installed - re-downloaded if ever needed'
           What='Driver installer packages already applied to your system.'
           Impact='Nothing. Your installed driver is unaffected.' }
        @{ Cat='Installer leftovers'; Name='NVIDIA app update artifacts'; Kind='Contents'; Risk='safe'
           Path=@("$PD\NVIDIA Corporation\NVIDIA app\UpdateFramework\ota-artifacts")
           Note='Already applied - refills after each NVIDIA app update'
           What='Update payloads the NVIDIA app already installed.'; Impact='Nothing.' }
        @{ Cat='Installer leftovers'; Name='Logitech G HUB update cache'; Kind='Contents'; Risk='safe'; Admin=$true
           Path=@("$PD\LGHUB\cache")
           Note='Needs Administrator - every G HUB update it ever downloaded'
           What='G HUB and device-firmware update packages, stored by hash and never pruned.'
           Impact='Nothing for the installed version - that lives in LGHUB\depots, which Burrow does not touch. G HUB downloads a package again only if a future update needs it.' }
        # The single biggest thing a driver update leaves behind. Every GPU driver
        # update stages a new 2-3 GB package and keeps the old one forever.
        @{ Cat='Driver leftovers'; Name='Superseded driver packages'; Kind='DriverStore'; Risk='safe'; Admin=$true
           Path=@("$W\System32\DriverStore\FileRepository")
           Note='Old driver versions Windows kept after updates - needs Administrator'
           What='Driver packages in the Windows DriverStore that a newer version has replaced.'
           Impact='Nothing changes about the drivers you are running. Burrow only lists a package when a NEWER version of the same .inf is staged AND Windows does not report it as bound to hardware. The newest package in every family is always kept, and so is anything in use. You lose the ability to roll back to those older versions.' }
        @{ Cat='Driver leftovers'; Name='NVIDIA installer extraction'; Kind='Contents'; Risk='safe'
           Path=@("$SD\NVIDIA")
           Note='Driver installers unpack here and never clean up'
           What='The folder NVIDIA setup extracts its payload into before installing.'
           Impact='Nothing. The driver is already installed. This folder is pure leftover and reappears after each update.' }
        @{ Cat='Driver leftovers'; Name='Driver rollback snapshot'; Kind='Contents'; Risk='slow'; Admin=$true
           Path=@("$W\LastGood.Tmp")
           Note='Needs Administrator - last-known-good driver snapshot'
           What='A copy Windows keeps so it can roll back a bad driver install.'
           Impact='Safe to remove once a driver update has proven stable. You lose the automatic "roll back driver" option for that update.' }
        @{ Cat='Installer leftovers'; Name='Visual Studio / .NET package cache'; Kind='Contents'; Risk='slow'; Admin=$true
           Path=@("$PD\Package Cache")
           Note='Needs Administrator - breaks offline Repair/Modify'
           What='Installer payloads Visual Studio and .NET keep so they can Repair or Modify without downloading.'
           Impact='Visual Studio and .NET still RUN fine. But Repair / Modify / Uninstall will need to re-download everything, and will fail with no internet.' }
        @{ Cat='Installer leftovers'; Name='Windows Installer patch cache'; Kind='Info'; Risk='blocked'
           Path=@("$W\Installer")
           Note='DO NOT delete by hand - breaks Office/VS repair. Use PatchCleaner.'
           What='Patch files Windows needs to repair, modify or uninstall Office and Visual Studio.'
           Impact='BURROW WILL NOT TOUCH THIS. Deleting a still-referenced patch permanently breaks Repair/Modify/Uninstall for Office and Visual Studio. Use PatchCleaner, which checks the registry first.' }

        @{ Cat='System'; Name='Windows logs'; Kind='Contents'; Risk='safe'; Admin=$true
           Path=@("$W\Logs")
           Note='Needs Administrator - setup and CBS logs'
           What='Servicing, setup and component-store logs.'
           Impact='Nothing, unless you are mid-way through diagnosing a failed Windows update.' }
        @{ Cat='System'; Name='Error reports'; Kind='Contents'; Risk='safe'
           Path=@("$L\Microsoft\Windows\WER", "$PD\Microsoft\Windows\WER")
           Note='Queued crash reports never sent to Microsoft'
           What='Windows Error Reporting queue.'
           Impact='Nothing. These are reports about past crashes.' }
        @{ Cat='System'; Name='User temp files'; Kind='Contents'; Risk='safe'; Path=@("$L\Temp")
           Note='Safe - skips anything currently in use'
           What='Scratch files written by every app you run.'
           Impact='Normally nothing. THE ONE RISK: if an installer is extracting right now, deleting its scratch files breaks that install. The 24h protection guards against this.' }
        @{ Cat='System'; Name='Crash dumps'; Kind='Contents'; Risk='safe'; Path=@("$L\CrashDumps")
           Note='Diagnostic files from crashed apps'
           What='Memory dumps written when an app crashed.'
           Impact='Nothing, unless you were about to send one to a developer.' }
        @{ Cat='System'; Name='Thumbnail cache'; Kind='Contents'; Risk='safe'; Path=@("$L\Microsoft\Windows\Explorer")
           Note='Explorer rebuilds thumbnails on demand'
           What='Thumbnail and icon cache databases.'
           Impact='Photo and video folders redraw thumbnails once, so they look slow the first time.' }
        @{ Cat='System'; Name='Recycle Bin'; Kind='RecycleBin'; Risk='slow'; Path=@('shell:RecycleBinFolder')
           Note='Permanently deletes everything in the bin'
           What='Everything currently sitting in your Recycle Bin.'
           Impact='PERMANENT AND UNDOABLE, even in Recycle Bin mode - there is nowhere further for it to go.' }
        @{ Cat='System'; Name='Windows temp'; Kind='Contents'; Risk='safe'; Admin=$true; Path=@("$W\Temp")
           Note='Needs Administrator'
           What='System-wide scratch directory.'
           Impact='Same as user temp: normally nothing, but avoid cleaning during an install.' }
        @{ Cat='System'; Name='Windows Update cache'; Kind='Contents'; Risk='safe'; Admin=$true
           Path=@("$W\SoftwareDistribution\Download")
           Note='Needs Administrator - Windows re-downloads what it needs'
           What='Update payloads Windows Update has downloaded.'
           Impact='Windows re-downloads anything it still needs. Not during an update install.' }
        @{ Cat='System'; Name='Delivery Optimization'; Kind='Contents'; Risk='safe'; Admin=$true
           Path=@("$W\ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization\Cache")
           Note='Needs Administrator - peer-to-peer update chunks'
           What='Update chunks cached to share with other PCs on your network.'
           Impact='Nothing for you. Other PCs may pull updates from the internet instead of from you.' }

        @{ Cat='Downloads'; Name='Old installers in Downloads'; Kind='Items'; Risk='slow'
           Path=@(Get-DownloadsFolder); Resolver='Get-OldInstaller'
           Note='Setup files you already ran - your own files, so never auto-selected'
           What='Installer files (.exe .msi .msix .appx .iso) at the top of your Downloads folder that have not changed in 14 days. Sub-folders are yours to organise and are not searched.'
           Impact='Programs you installed keep working - an installer is only needed to install. To reinstall, you download it again. CHECK THE LIST FIRST: a portable tool you run straight from Downloads is an .exe too, and would go with the rest.' }

        # Big, legitimate, and not Burrow's to delete - but the user cannot fix what
        # they cannot see, so these are sized and explained.
        @{ Cat='Move or shrink'; Name='WSL Linux disks'; Kind='Info'; Risk='manual'
           Path=@(); Resolver='Get-WslDiskImage'
           Note='Grow but never shrink - move them to a roomier drive'
           What='Each WSL 2 distro lives in one ext4.vhdx file. It grows as Linux writes files and does not give the space back when they are deleted.'
           Impact='Burrow will not touch these - deleting one deletes that whole Linux install. To free this drive, move a distro elsewhere: "wsl --shutdown", then "wsl --manage <Distro> --move D:\WSL\<Distro>" (WSL 2.3 or newer; "wsl -l -v" lists the names). Older WSL: wsl --export, --unregister, then --import on the new drive.' }
        @{ Cat='Move or shrink'; Name='Docker Desktop disk'; Kind='Info'; Risk='manual'
           Path=@("$L\Docker\wsl\disk\docker_data.vhdx","$L\Docker\wsl\data\ext4.vhdx")
           Note='All images, containers and volumes - prune or move it'
           What='The virtual disk holding every Docker image, container, volume and build cache.'
           Impact='Burrow will not touch this - it holds your containers and volumes. "docker system prune -a" frees unused images and build cache inside it. To move it off this drive: Docker Desktop > Settings > Resources > Advanced > Disk image location.' }
        @{ Cat='Move or shrink'; Name='Hibernation file'; Kind='Info'; Risk='manual'
           Path=@("$SD\hiberfil.sys")
           Note='Shrink with powercfg /h /type reduced, or remove with powercfg /h off'
           What='Windows writes memory here to hibernate, and to boot faster with Fast Startup. Its size follows how much RAM you have.'
           Impact='Burrow will not touch this - Windows owns it and recreates it. From an Administrator terminal: "powercfg /h /type reduced" roughly halves it and keeps Fast Startup, but removes Hibernate; "powercfg /h off" deletes it and turns off both.' }
    )
}

# ============================================================= RESOLVERS ======
$script:ChromiumCacheDirs = @('Cache','Code Cache','GPUCache','Service Worker\CacheStorage',
                              'Service Worker\ScriptCache','DawnGraphiteCache','DawnWebGPUCache',
                              'GrShaderCache','ShaderCache')

function Get-ProfileCachePaths {
    param([string]$UserDataDir)
    if (-not (Test-Path -LiteralPath $UserDataDir)) { return @() }
    $out = @()
    Get-ChildItem -LiteralPath $UserDataDir -Directory -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -eq 'Default' -or $_.Name -like 'Profile *' -or $_.Name -eq 'System Profile' } |
        ForEach-Object {
            foreach ($c in $script:ChromiumCacheDirs) {
                $p = Join-Path $_.FullName $c
                if (Test-Path -LiteralPath $p) { $out += $p }
            }
        }
    $out
}

<#
    Dead folders in a VS Code-style extensions directory.

    extensions.json is the editor's own list of what is installed, so it is the
    authority: nothing it references is ever returned. Beyond that, two kinds:
      - folders named in .obsolete (the editor meant to delete them and did not)
      - hidden .<guid> folders, which are half-extracted installs
    If extensions.json is missing, an obsolete folder is only returned when a
    different version of the same extension sits beside it.
#>
function Get-StaleEditorExtension {
    param([string[]]$Roots)
    $guidDir = '^\.[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    foreach ($root in $Roots) {
        if (-not (Test-Path -LiteralPath $root -PathType Container)) { continue }
        $dirs = @(Get-ChildItem -LiteralPath $root -Directory -Force -ErrorAction SilentlyContinue)

        $registered = $null
        $manifest = Join-Path $root 'extensions.json'
        if (Test-Path -LiteralPath $manifest) {
            try {
                $registered = @((Get-Content -LiteralPath $manifest -Raw | ConvertFrom-Json) |
                                ForEach-Object { "$($_.relativeLocation)".ToLower() } | Where-Object { $_ })
            } catch { $registered = $null }
        }
        if ($null -eq $registered) {
            # Unreadable manifest: only the guid folders are unambiguous.
            $registered = @()
            $strict = $true
        } else { $strict = $false }

        $obsolete = @()
        $obsFile = Join-Path $root '.obsolete'
        if (Test-Path -LiteralPath $obsFile) {
            try {
                $j = Get-Content -LiteralPath $obsFile -Raw | ConvertFrom-Json
                $obsolete = @($j.PSObject.Properties | Where-Object { $_.Value } | ForEach-Object { $_.Name.ToLower() })
            } catch { }
        }

        foreach ($d in $dirs) {
            $name = $d.Name.ToLower()
            if ($registered -contains $name) { continue }
            if ($name -match $guidDir) { $d.FullName; continue }
            if ($obsolete -notcontains $name) { continue }
            if ($strict) {
                # Same extension id, different version, also present?
                $id = if ($name -match '^(.+?)-\d+\.\d+') { $Matches[1] } else { $null }
                $sibling = $id -and @($dirs | Where-Object {
                    $_.Name.ToLower() -ne $name -and $_.Name.ToLower() -like "$id-*" -and $obsolete -notcontains $_.Name.ToLower() }).Count
                if (-not $sibling) { continue }
            }
            $d.FullName
        }
    }
}

<#
    Playwright browser builds that a newer build of the same browser supersedes.
    Folders are named <browser>-<revision> (chromium-1208, chromium_headless_shell-
    1254, ffmpeg-1011). The highest revision of each browser is always kept.
#>
function Get-StalePlaywrightBuild {
    param([string[]]$Roots)
    foreach ($root in $Roots) {
        if (-not (Test-Path -LiteralPath $root -PathType Container)) { continue }
        $builds = foreach ($d in (Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue)) {
            if ($d.Name -match '^(?<family>[a-z][a-z0-9_]*)-(?<rev>\d+)$') {
                [pscustomobject]@{ Family = $Matches.family; Rev = [int]$Matches.rev; Path = $d.FullName }
            }
        }
        foreach ($g in ($builds | Group-Object Family)) {
            if ($g.Count -lt 2) { continue }
            $newest = ($g.Group | Sort-Object Rev -Descending | Select-Object -First 1).Rev
            $g.Group | Where-Object { $_.Rev -lt $newest } | ForEach-Object { $_.Path }
        }
    }
}

# The real Downloads folder, which may have been moved (to D:, or into OneDrive).
function Get-DownloadsFolder {
    $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders'
    try {
        $v = (Get-ItemProperty $key -ErrorAction Stop).'{374DE290-123F-4565-9164-39C4925E467B}'
        if ($v) { return [Environment]::ExpandEnvironmentVariables($v).TrimEnd('\') }
    } catch { }
    Join-Path $env:USERPROFILE 'Downloads'
}

$script:InstallerExtensions = @('.exe', '.msi', '.msix', '.msixbundle', '.appx', '.appxbundle', '.iso')

# Installer files at the top level of each root, untouched for MinDays.
function Get-OldInstaller {
    param([string[]]$Roots, [int]$MinDays = 14)
    $cutoff = (Get-Date).AddDays(-$MinDays)
    foreach ($root in ($Roots | Select-Object -Unique)) {
        if (-not (Test-Path -LiteralPath $root -PathType Container)) { continue }
        Get-ChildItem -LiteralPath $root -File -ErrorAction SilentlyContinue |
            Where-Object { $script:InstallerExtensions -contains $_.Extension.ToLower() -and $_.LastWriteTime -lt $cutoff } |
            ForEach-Object { $_.FullName }
    }
}

# The ext4.vhdx of every registered WSL distro, except Docker Desktop's own,
# which the Docker row already covers.
function Get-WslDiskImage {
    param([string[]]$Roots)
    $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss'
    if (-not (Test-Path $key)) { return }
    $docker = (Join-Path $env:LOCALAPPDATA 'Docker').ToLower()
    foreach ($k in (Get-ChildItem $key -ErrorAction SilentlyContinue)) {
        $base = (Get-ItemProperty $k.PSPath -ErrorAction SilentlyContinue).BasePath
        if (-not $base) { continue }
        $base = $base -replace '^\\\\\?\\', ''
        if ($base.ToLower().StartsWith($docker)) { continue }
        $vhd = Join-Path $base 'ext4.vhdx'
        if (Test-Path -LiteralPath $vhd) { $vhd }
    }
}

# =============================================================== MEASURING ====
# The paths a target covers right now. DriverStore is handled by Measure-Target,
# which needs the package list as well as the folders.
function Resolve-TargetPaths {
    param($Target)
    $paths = switch ($Target.Kind) {
        'ProfileCache' { @(Get-ProfileCachePaths $Target.Path[0]) }
        'DriverStore'  { @(Get-SupersededDrivers | Where-Object { $_.Folder } | ForEach-Object { $_.Folder }) }
        default {
            if ($Target.Resolver) { @(& $Target.Resolver -Roots @($Target.Path)) }
            else { @($Target.Path) }
        }
    }
    @($paths | Where-Object { $_ })
}

# Sizes one target. Used by the Clean tab's background scan and by -Report, so
# both always agree. Whitelisted paths are dropped before measuring.
function Measure-Target {
    param($Target, [int]$Index)
    $extra = ''
    if ($Target.Kind -eq 'DriverStore') {
        $sd = @(Get-SupersededDrivers)
        $extra = ($sd | ForEach-Object {
            "  {0}  {1}  v{2}  (superseded by v{3})" -f $_.Published, $_.Original, $_.Version, $_.SupersededBy }) -join "`n"
        $paths = @($sd | Where-Object { $_.Folder } | ForEach-Object { $_.Folder })
    } else {
        $paths = Resolve-TargetPaths $Target
    }
    $paths = @($paths | Where-Object { -not (Test-Whitelisted $_) })
    $bytes = [int64]0
    foreach ($p in $paths) { $bytes += Get-TreeBytes $p }
    [pscustomobject]@{
        Index = $Index; Cat = $Target.Cat; Name = $Target.Name; Bytes = $bytes; Note = $Target.Note
        Admin = [bool]$Target.Admin; Kind = $Target.Kind; Risk = $Target.Risk
        What = $Target.What; Impact = $Target.Impact; Paths = $paths; Extra = $extra
        Closed = @($Target.Closed | Where-Object { $_ })
    }
}
