<#
  setup-windows.ps1 - sets up a Windows PC for the glasses-sidekick project.

  1. Extract the starter zip to a folder such as C:\Users\<you>\glasses-sidekick
  2. Open PowerShell in that folder and run:
       powershell -ExecutionPolicy Bypass -File .\setup-windows.ps1

  What it does:
    1. Offers to remove the Microsoft Store versions of iTunes and iCloud (Sideloadly needs Apple's web versions).
    2. Installs Python 3.12, Git, GitHub CLI, Tailscale, iTunes and iCloud with winget.
    3. Downloads Sideloadly from sideloadly.io, shows its signature and starts its installer.
    4. Signs the GitHub CLI in and connects this folder to your PUBLIC repo glasses-sidekick (creating it if it's missing).
    5. Creates .env (with a random bearer token) and PRIVATE.md, which git ignores.
    6. Adds Meta's Device Access Toolkit plugin to Claude Code.
  Windows asks you to allow changes for some installers; approve the ones from these apps.
  Nothing here touches your Anthropic API key: you paste that into .env yourself.
#>

$ErrorActionPreference = 'Continue'
$repoName = 'glasses-sidekick'
$root = $PSScriptRoot
if (-not $root) { $root = (Get-Location).Path }

function Say($msg)  { Write-Host "`n==> $msg" -ForegroundColor Cyan }
function Warn($msg) { Write-Host $msg -ForegroundColor Yellow }
function Update-SessionPath {
    $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
}

if (-not (Test-Path (Join-Path $root 'SPEC.md'))) {
    Warn "Run this from the extracted starter folder (the one that has SPEC.md in it)."
    exit 1
}
if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
    Warn "winget wasn't found. Install 'App Installer' from the Microsoft Store, then run this again."
    exit 1
}

# 1. Sideloadly needs Apple's web versions of iTunes and iCloud, not the Microsoft Store ones.
Say "Checking for Microsoft Store versions of iTunes and iCloud"
$storeApple = Get-AppxPackage | Where-Object { $_.Name -like 'AppleInc.iTunes*' -or $_.Name -like 'AppleInc.iCloud*' }
if ($storeApple) {
    Warn ("Found: " + ($storeApple.Name -join ', '))
    if ((Read-Host "Uninstall them so Sideloadly can see your iPhone? (y/n)") -eq 'y') {
        $storeApple | Remove-AppxPackage
    } else {
        Warn "Sideloadly may not detect your iPhone until they're removed."
    }
} else {
    Write-Host "None found."
}

# 2. Tools from winget (each installer comes from its publisher).
$packages = @(
    @{ Id = 'Python.Python.3.12';  Name = 'Python 3.12' },
    @{ Id = 'Git.Git';             Name = 'Git' },
    @{ Id = 'GitHub.cli';          Name = 'GitHub CLI' },
    @{ Id = 'Tailscale.Tailscale'; Name = 'Tailscale' },
    @{ Id = 'Apple.iTunes';        Name = "iTunes (Apple's web version)" },
    @{ Id = 'Apple.iCloud';        Name = "iCloud (Apple's web version)" }
)
foreach ($p in $packages) {
    Say "Installing $($p.Name)"
    winget install --id $p.Id --exact --source winget --accept-package-agreements --accept-source-agreements
    if ($LASTEXITCODE -ne 0) { Warn "winget returned $LASTEXITCODE for $($p.Name). 'Already installed' is fine." }
}
Update-SessionPath

# 3. Sideloadly isn't in winget: download the official installer.
Say "Downloading Sideloadly from sideloadly.io"
$installer = Join-Path $env:TEMP 'SideloadlySetup64.exe'
try {
    Invoke-WebRequest -Uri 'https://sideloadly.io/SideloadlySetup64.exe' -OutFile $installer -UseBasicParsing
    $sig = Get-AuthenticodeSignature $installer
    Write-Host "Installer signature: $($sig.Status) $($sig.SignerCertificate.Subject)"
    $run = $true
    if ($sig.Status -ne 'Valid') {
        $run = ((Read-Host "The signature isn't marked Valid. Run the installer anyway? (y/n)") -eq 'y')
    }
    if ($run) { Start-Process -FilePath $installer -Wait }
    else { Warn "Skipped. Get Sideloadly from https://sideloadly.io when you're ready." }
} catch {
    Warn "Download failed: $($_.Exception.Message). Get it from https://sideloadly.io"
}

# 4. Connect this folder to your GitHub repo (created and filled already; made here if it's missing).
Say "Connecting this folder to your GitHub repo"
if (-not (Get-Command git -ErrorAction SilentlyContinue) -or -not (Get-Command gh -ErrorAction SilentlyContinue)) {
    Warn "Git or the GitHub CLI isn't on PATH yet. Open a new PowerShell window in this folder and run the script again."
    exit 1
}
Push-Location $root
if (-not (git config --global user.name)) {
    git config --global user.name (Read-Host "Name for your git commits")
    git config --global user.email (Read-Host "Email for your git commits (your GitHub noreply address works)")
}
gh auth status *> $null
if ($LASTEXITCODE -ne 0) {
    Write-Host "Sign the GitHub CLI in to your account (a browser window opens)."
    gh auth login --web --git-protocol https
}
gh auth status *> $null
if ($LASTEXITCODE -ne 0) {
    Warn "The GitHub CLI isn't signed in, so this folder isn't connected to GitHub yet. Run 'gh auth login', then run this script again."
} elseif (-not (Test-Path '.git')) {
    $login = gh api user -q .login
    $slug = "$login/$repoName"
    gh repo view $slug *> $null
    if ($LASTEXITCODE -eq 0) {
        git init -b main
        git remote add origin "https://github.com/$slug.git"
        git fetch origin
        if (git ls-remote --heads origin main) {
            # Adopt the history already on GitHub; the files in this folder stay exactly as they are.
            git update-ref refs/heads/main refs/remotes/origin/main
            git reset -q
            git branch --set-upstream-to=origin/main main
        } else {
            git add .
            git commit -m "Starter files: SPEC, setup script and templates"
            git push -u origin main
        }
    } elseif ((Read-Host "Create the PUBLIC GitHub repo $slug and push the starter files? (y/n)") -eq 'y') {
        git init -b main
        git add .
        git commit -m "Starter files: SPEC, setup script and templates"
        gh repo create $repoName --public --source . --remote origin --push
    }
    if ($login -ne 'monsterj2015') {
        Warn "SPEC.md lists the repo as monsterj2015/$repoName. Change that line to $slug."
    }
}

# 5. Local-only files (both are in .gitignore).
Say "Creating your local-only files"
if (-not (Test-Path '.env')) {
    Copy-Item '.env.example' '.env'
    $bytes = New-Object byte[] 32
    [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    $token = [Convert]::ToBase64String($bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_')
    (Get-Content '.env') -replace '^SIDEKICK_BEARER_TOKEN=.*$', "SIDEKICK_BEARER_TOKEN=$token" | Set-Content '.env'
    Write-Host "Created .env with a random bearer token. Add your Anthropic API key to it."
}
if (-not (Test-Path 'PRIVATE.md')) {
    Copy-Item 'PRIVATE.example.md' 'PRIVATE.md'
    Write-Host "Created PRIVATE.md. Fill it in; it never leaves your PC."
}
Pop-Location

# 6. Meta's Claude Code plugin.
Say "Adding Meta's Device Access Toolkit plugin to Claude Code"
if (Get-Command claude -ErrorAction SilentlyContinue) {
    claude plugin marketplace add meta/meta-wearables-dat-ios
    claude plugin install mwdat-ios@mwdat-ios-marketplace
} else {
    Warn "Claude Code wasn't found. Install it, then run:"
    Write-Host "  claude plugin marketplace add meta/meta-wearables-dat-ios"
    Write-Host "  claude plugin install mwdat-ios@mwdat-ios-marketplace"
}

Say "Done. Still to do by hand:"
Write-Host "  - Open Tailscale and sign in, then install Tailscale on your iPhone with the same account."
Write-Host "  - Add your Anthropic API key to $root\.env"
Write-Host "  - Fill in $root\PRIVATE.md"
Write-Host "  - In this folder run: claude   then /model fable, Shift+Tab to plan mode, and send:"
Write-Host "      Read SPEC.md and run Phase 0. Show me the plan first."
