#requires -Version 7.0
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
param(
    # Where your nvim config should live (stow-like: default = current directory)
    [string]$NvimTargetDir = (Resolve-Path -LiteralPath $PWD).Path,

    # Link location (AppData\Local\nvim)
    [string]$NvimLink = (Join-Path $env:LOCALAPPDATA 'nvim'),

    # Replace an existing link/path if it points somewhere else
    [switch]$Force,

    # Dry run mode (no changes). Uses PowerShell's native ShouldProcess/WhatIf engine.
    [switch]$DryRun
)

if ($DryRun) { $WhatIfPreference = $true }

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
# Check native exit codes explicitly, including expected nonzero inventory results.
$PSNativeCommandUseErrorActionPreference = $false

function Write-Info([string]$msg) { Write-Host "[$(Get-Date -Format o)] [INFO] $msg`n" }
function Write-Warn([string]$msg) { Write-Warning "[$(Get-Date -Format o)] [WARNING] $msg`n" }

function Invoke-IfApproved {
    param(
        [Parameter(Mandatory)][string]$Action,
        [Parameter(Mandatory)][string]$Target,
        [Parameter(Mandatory)][scriptblock]$Do
    )

    if ($PSCmdlet.ShouldProcess($Target, $Action)) {
        & $Do
    } else {
        Write-Info "[DryRun] $($Action): $Target"
    }
}

function Assert-Command([string]$Name) {
    if (-not (Get-Command $Name -ErrorAction SilentlyContinue)) {
        throw "Required command not found on PATH: $Name"
    }
}

function Assert-ExitCode {
    param(
        [Parameter(Mandatory)][string]$Action,
        [Parameter(Mandatory)][int]$ExitCode,
        [int[]]$Allowed = @(0)
    )
    if ($ExitCode -notin $Allowed) {
        throw "$Action failed with exit code $ExitCode."
    }
}

function Ensure-Scoop {
    if (Get-Command scoop -ErrorAction SilentlyContinue) {
        Write-Info "Scoop already installed."
        return
    }

    Invoke-IfApproved -Action 'Install Scoop' -Target 'CurrentUser' -Do {
        Write-Info "Installing Scoop..."
        Invoke-WebRequest -UseBasicParsing "https://get.scoop.sh" | Invoke-Expression
    }

    # In DryRun, scoop won't actually exist; don't error.
    if (-not $WhatIfPreference -and -not (Get-Command scoop -ErrorAction SilentlyContinue)) {
        throw "Scoop install completed but 'scoop' command is still not available."
    }
}

function Ensure-ScoopBucket([string]$BucketName) {
    Assert-Command scoop
    Write-Info "Checking Scoop bucket: $BucketName (scoop bucket list)"
    $buckets = @(scoop bucket list)
    # Scoop returns 2 when there are no buckets, otherwise 0 for a successful inventory.
    Assert-ExitCode -Action 'scoop bucket list' -ExitCode $LASTEXITCODE -Allowed @(0, 2)
    if ($buckets -and $BucketName -in $buckets.Name) {
        Write-Info "Scoop bucket already added: $BucketName"
        return
    }

    Invoke-IfApproved -Action 'Add scoop bucket' -Target $BucketName -Do {
        scoop bucket add $BucketName
        Assert-ExitCode -Action "scoop bucket add $BucketName" -ExitCode $LASTEXITCODE
        Write-Info "Added scoop bucket: $BucketName"
    }
}

function Ensure-ScoopPackage([string]$PackageName) {
    Assert-Command scoop
    Write-Info "Checking Scoop package: $PackageName (scoop list)"
    $apps = @(scoop list)
    # Scoop returns 1 when no apps are installed; otherwise successful inventory is 0.
    Assert-ExitCode -Action 'scoop list' -ExitCode $LASTEXITCODE -Allowed @(0, 1)
    $installed = @($apps | Where-Object { $_.Name -eq $PackageName })
    if ($installed | Where-Object { $_.Info -match 'Install failed' -or -not $_.Version }) {
        throw "Scoop reports an incomplete installation of $PackageName. Repair it explicitly before rerunning."
    }
    if ($installed.Count -gt 0) {
        Write-Info "Scoop package already installed: $PackageName ($($installed[0].Version))"
        return
    }

    Invoke-IfApproved -Action 'Install scoop package' -Target $PackageName -Do {
        Write-Info "Running scoop install $PackageName"
        scoop install $PackageName
        Assert-ExitCode -Action "scoop install $PackageName" -ExitCode $LASTEXITCODE
        $verified = @(scoop list "^$([regex]::Escape($PackageName))$")
        Assert-ExitCode -Action "scoop list $PackageName" -ExitCode $LASTEXITCODE
        if (-not ($verified | Where-Object { $_.Name -eq $PackageName -and $_.Version -and $_.Info -notmatch 'Install failed' })) {
            throw "Scoop did not report a successful installation of $PackageName."
        }
        Write-Info "Installed scoop package: $PackageName"
    }
}

function Ensure-LatestNeovim {
    Assert-Command scoop

    # This updates Scoop itself and its bucket metadata, not every installed app.
    Invoke-IfApproved -Action 'Refresh Scoop and bucket metadata' -Target 'CurrentUser' -Do {
        Write-Info "Refreshing Scoop and bucket metadata (scoop update)"
        scoop update
        Assert-ExitCode -Action 'scoop update' -ExitCode $LASTEXITCODE
    }

    $apps = @(scoop list '^neovim
    Assert-Command npm
    Write-Info "Checking npm global package: $PackageName (npm ls -g)"
    $list = npm ls -g --depth=0 --parseable
    Assert-ExitCode -Action 'npm ls -g' -ExitCode $LASTEXITCODE
    Write-Info "Completed npm package check: $PackageName"
    if ($list -and ($list | Select-String -Pattern "[\\/]$PackageName$" -Quiet)) {
        Write-Info "npm global already installed: $PackageName"
        return
    }

    Invoke-IfApproved -Action 'Install npm global' -Target $PackageName -Do {
        Write-Info "Running npm install -g $PackageName"
        npm install -g $PackageName
        Assert-ExitCode -Action "npm install -g $PackageName" -ExitCode $LASTEXITCODE
        Write-Info "Installed npm global: $PackageName"
    }
}

function Ensure-PipPackage([string[]]$Packages) {
    Assert-Command pip
    Write-Info "Inventorying installed Python distributions (pip list --format=json)"
    $json = pip --disable-pip-version-check list --format=json
    Assert-ExitCode -Action 'pip list' -ExitCode $LASTEXITCODE
    $installed = @(($json -join "`n") | ConvertFrom-Json)
    $names = @($installed | ForEach-Object { $_.name -replace '[-_.]+', '-' })

    foreach ($pkg in $Packages) {
        $baseName = ($pkg -replace '\[.*\]$', '') -replace '[-_.]+', '-'
        $hasExtras = $pkg -match '\[.*\]$'
        Write-Info "Checking pip requirement: $pkg"

        if ($baseName -in $names -and -not $hasExtras) {
            Write-Info "pip package already present: $baseName"
            continue
        }

        # An installed base distribution does not prove optional dependencies are present.
        # Let pip ensure the requested requirement without upgrading satisfied versions.
        Invoke-IfApproved -Action 'Ensure pip requirement' -Target $pkg -Do {
            Write-Info "Running pip install $pkg (no upgrade requested)"
            pip --disable-pip-version-check install $pkg
            Assert-ExitCode -Action "pip install $pkg" -ExitCode $LASTEXITCODE
            Write-Info "pip requirement satisfied: $pkg"
        }
    }
}

function Ensure-Junction([string]$Link, [string]$Target) {
    $resolvedTarget = (Resolve-Path -LiteralPath $Target).Path

    if (Test-Path -LiteralPath $Link) {
        $item = Get-Item -LiteralPath $Link -Force

        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            $linkType = $item.LinkType
            $existingTargets = @(@($item.Target) | Where-Object { $_ }) # Outer @() forces result as array incase of 1 element so .Count is always valid

            if ($linkType -eq 'Junction' -and $existingTargets.Count -gt 0) {
                $existing = (Resolve-Path -LiteralPath $existingTargets[0]).Path
                if ($existing -eq $resolvedTarget) {
                    Write-Info "Junction already correct: $Link -> $resolvedTarget"
                    return
                }

                if (-not $Force) {
                    throw "Junction exists but points elsewhere: $Link -> $existing (wanted $resolvedTarget). Use -Force to replace."
                }

                Invoke-IfApproved -Action 'Remove junction' -Target $Link -Do {
                    Remove-Item -LiteralPath $Link -Force
                    Write-Info "Removed existing junction: $Link"
                }
            } else {
                if (-not $Force) {
                    throw "Path exists and is not a junction we can manage safely: $Link (LinkType=$linkType). Use -Force to replace."
                }

                Invoke-IfApproved -Action 'Remove existing path' -Target $Link -Do {
                    Remove-Item -LiteralPath $Link -Recurse -Force
                    Write-Info "Removed existing path: $Link"
                }
            }
        } else {
            if (-not $Force) {
                throw "Path exists and is not a link: $Link. Use -Force to remove & replace."
            }

            Invoke-IfApproved -Action 'Remove existing non-link path' -Target $Link -Do {
                Remove-Item -LiteralPath $Link -Recurse -Force
                Write-Info "Removed existing path: $Link"
            }
        }
    }

    Invoke-IfApproved -Action 'Create junction' -Target "$Link -> $resolvedTarget" -Do {
        New-Item -ItemType Junction -Path $Link -Target $resolvedTarget | Out-Null
        Write-Info "Created junction: $Link -> $resolvedTarget"
    }
}

try {
    Write-Info "=== NVIM Windows setup start ==="
    Write-Info "NvimTargetDir: $NvimTargetDir"
    Write-Info "NvimLink:      $NvimLink"
    Write-Info "Force:         $Force"
    Write-Info "DryRun:        $DryRun"

    # Respect existing execution policy; this running script does not need to modify it.
    Write-Info "Effective PowerShell execution policy: $(Get-ExecutionPolicy)"

    Ensure-Scoop

    # Scoop uses Git to manage buckets. Install Git before adding any buckets.
    if (Get-Command scoop -ErrorAction SilentlyContinue) {
        if (Get-Command git -ErrorAction SilentlyContinue) {
            Write-Info "Git already available on PATH."
        } else {
            Ensure-ScoopPackage git

            # A dry run intentionally does not install Git.
            if (-not $WhatIfPreference -and -not (Get-Command git -ErrorAction SilentlyContinue)) {
                throw "Git install completed but 'git' command is still not available. Restart your terminal and re-run."
            }
        }
    } else {
        Write-Info "[DryRun] Would install Git via Scoop before adding buckets."
    }

    if (-not (Get-Command scoop -ErrorAction SilentlyContinue)) {
        Write-Info "[DryRun] Scoop not present (expected). Would proceed with scoop installs after install."
    } else {
        # Buckets
        Ensure-ScoopBucket extras
        Ensure-ScoopBucket versions

        # Core tools
        Ensure-ScoopPackage nodejs
        Ensure-ScoopPackage ripgrep
        Ensure-ScoopPackage universal-ctags
        Ensure-ScoopPackage miniconda3
        Ensure-ScoopPackage vcredist2022
        Ensure-ScoopPackage 7zip

        # Neovim
        Ensure-LatestNeovim
        Ensure-ScoopPackage neovim-qt

        # Lua language server (now in scoop)
        Ensure-ScoopPackage lua-language-server
    }

    # Language servers / python tooling
    Write-Info "Completed Scoop package phase; checking npm availability."
    if (Get-Command npm -ErrorAction SilentlyContinue) {
        Ensure-NpmGlobalPackage vim-language-server
        Ensure-NpmGlobalPackage bash-language-server
    } else {
        Write-Info "[DryRun] Would install npm globals: vim-language-server, bash-language-server (requires npm on PATH)."
        if (-not $WhatIfPreference) {
            Write-Warn "npm not found. If you just installed nodejs via scoop, restart your terminal and re-run."
        }
    }

    Write-Info "Completed npm phase; checking pip availability."
    if (Get-Command pip -ErrorAction SilentlyContinue) {
        Ensure-PipPackage @(
            "pynvim",
            "python-lsp-server[all]",
            "pylsp-mypy",
            "python-lsp-isort"
        )
    } else {
        Write-Info "[DryRun] Would install pip packages: pynvim, python-lsp-server[all], pylsp-mypy, python-lsp-isort (requires pip on PATH)."
        if (-not $WhatIfPreference) {
            Write-Warn "pip not found. If you're relying on miniconda3, ensure its shims are on PATH or open a new terminal."
        }
    }

    # stow-like: link AppData\Local\nvim -> current working dir (or -NvimTargetDir)
    Write-Info "Completed pip phase; checking configuration junction."
    Ensure-Junction -Link $NvimLink -Target $NvimTargetDir

    Write-Info "=== NVIM Windows setup complete ==="
}
catch {
    Write-Error "Setup failed: $($_.Exception.Message)"
    throw
}
)
    Assert-ExitCode -Action 'scoop list neovim' -ExitCode $LASTEXITCODE -Allowed @(0, 1)
    $installed = @($apps | Where-Object { $_.Name -eq 'neovim' })

    # Do not touch machine-wide installations, held versions or alternate sources.
    if ($installed.Count -gt 1 -or ($installed | Where-Object { $_.Info -match 'Global install' })) {
        throw 'A global or ambiguous Neovim installation exists. Resolve it explicitly; this installer manages per-user Scoop Neovim only.'
    }
    if ($installed | Where-Object { $_.Info -match 'Install failed' -or -not $_.Version }) {
        throw 'Scoop reports an incomplete Neovim installation. Repair it explicitly before rerunning.'
    }
    if ($installed.Count -gt 0 -and $installed[0].Source -ne 'main') {
        throw "Existing Neovim source is '$($installed[0].Source)', not Scoop main. Resolve the source explicitly before updating."
    }

    if ($installed.Count -eq 0) {
        Invoke-IfApproved -Action 'Install stable Neovim from Scoop main' -Target 'neovim' -Do {
            scoop install main/neovim
            Assert-ExitCode -Action 'scoop install main/neovim' -ExitCode $LASTEXITCODE
        }
    } else {
        Write-Info "Existing Scoop Neovim version: $($installed[0].Version)"
        if ($installed[0].Info -match 'Held package') {
            Write-Warn 'Neovim is held. The installer will not override that hold.'
        } else {
            Invoke-IfApproved -Action 'Update stable Neovim only' -Target 'neovim' -Do {
                scoop update neovim
                Assert-ExitCode -Action 'scoop update neovim' -ExitCode $LASTEXITCODE
            }
        }
    }

    if ($WhatIfPreference) {
        Write-Info '[DryRun] Would verify the installed Neovim version and PATH executable against the refreshed main manifest.'
        return
    }

    $current = @(scoop list '^neovim
    Assert-Command npm
    Write-Info "Checking npm global package: $PackageName (npm ls -g)"
    $list = npm ls -g --depth=0 --parseable
    Assert-ExitCode -Action 'npm ls -g' -ExitCode $LASTEXITCODE
    Write-Info "Completed npm package check: $PackageName"
    if ($list -and ($list | Select-String -Pattern "[\\/]$PackageName$" -Quiet)) {
        Write-Info "npm global already installed: $PackageName"
        return
    }

    Invoke-IfApproved -Action 'Install npm global' -Target $PackageName -Do {
        Write-Info "Running npm install -g $PackageName"
        npm install -g $PackageName
        Assert-ExitCode -Action "npm install -g $PackageName" -ExitCode $LASTEXITCODE
        Write-Info "Installed npm global: $PackageName"
    }
}

function Ensure-PipPackage([string[]]$Packages) {
    Assert-Command pip
    Write-Info "Inventorying installed Python distributions (pip list --format=json)"
    $json = pip --disable-pip-version-check list --format=json
    Assert-ExitCode -Action 'pip list' -ExitCode $LASTEXITCODE
    $installed = @(($json -join "`n") | ConvertFrom-Json)
    $names = @($installed | ForEach-Object { $_.name -replace '[-_.]+', '-' })

    foreach ($pkg in $Packages) {
        $baseName = ($pkg -replace '\[.*\]$', '') -replace '[-_.]+', '-'
        $hasExtras = $pkg -match '\[.*\]$'
        Write-Info "Checking pip requirement: $pkg"

        if ($baseName -in $names -and -not $hasExtras) {
            Write-Info "pip package already present: $baseName"
            continue
        }

        # An installed base distribution does not prove optional dependencies are present.
        # Let pip ensure the requested requirement without upgrading satisfied versions.
        Invoke-IfApproved -Action 'Ensure pip requirement' -Target $pkg -Do {
            Write-Info "Running pip install $pkg (no upgrade requested)"
            pip --disable-pip-version-check install $pkg
            Assert-ExitCode -Action "pip install $pkg" -ExitCode $LASTEXITCODE
            Write-Info "pip requirement satisfied: $pkg"
        }
    }
}

function Ensure-Junction([string]$Link, [string]$Target) {
    $resolvedTarget = (Resolve-Path -LiteralPath $Target).Path

    if (Test-Path -LiteralPath $Link) {
        $item = Get-Item -LiteralPath $Link -Force

        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            $linkType = $item.LinkType
            $existingTargets = @(@($item.Target) | Where-Object { $_ }) # Outer @() forces result as array incase of 1 element so .Count is always valid

            if ($linkType -eq 'Junction' -and $existingTargets.Count -gt 0) {
                $existing = (Resolve-Path -LiteralPath $existingTargets[0]).Path
                if ($existing -eq $resolvedTarget) {
                    Write-Info "Junction already correct: $Link -> $resolvedTarget"
                    return
                }

                if (-not $Force) {
                    throw "Junction exists but points elsewhere: $Link -> $existing (wanted $resolvedTarget). Use -Force to replace."
                }

                Invoke-IfApproved -Action 'Remove junction' -Target $Link -Do {
                    Remove-Item -LiteralPath $Link -Force
                    Write-Info "Removed existing junction: $Link"
                }
            } else {
                if (-not $Force) {
                    throw "Path exists and is not a junction we can manage safely: $Link (LinkType=$linkType). Use -Force to replace."
                }

                Invoke-IfApproved -Action 'Remove existing path' -Target $Link -Do {
                    Remove-Item -LiteralPath $Link -Recurse -Force
                    Write-Info "Removed existing path: $Link"
                }
            }
        } else {
            if (-not $Force) {
                throw "Path exists and is not a link: $Link. Use -Force to remove & replace."
            }

            Invoke-IfApproved -Action 'Remove existing non-link path' -Target $Link -Do {
                Remove-Item -LiteralPath $Link -Recurse -Force
                Write-Info "Removed existing path: $Link"
            }
        }
    }

    Invoke-IfApproved -Action 'Create junction' -Target "$Link -> $resolvedTarget" -Do {
        New-Item -ItemType Junction -Path $Link -Target $resolvedTarget | Out-Null
        Write-Info "Created junction: $Link -> $resolvedTarget"
    }
}

try {
    Write-Info "=== NVIM Windows setup start ==="
    Write-Info "NvimTargetDir: $NvimTargetDir"
    Write-Info "NvimLink:      $NvimLink"
    Write-Info "Force:         $Force"
    Write-Info "DryRun:        $DryRun"

    # Respect existing execution policy; this running script does not need to modify it.
    Write-Info "Effective PowerShell execution policy: $(Get-ExecutionPolicy)"

    Ensure-Scoop

    # Scoop uses Git to manage buckets. Install Git before adding any buckets.
    if (Get-Command scoop -ErrorAction SilentlyContinue) {
        if (Get-Command git -ErrorAction SilentlyContinue) {
            Write-Info "Git already available on PATH."
        } else {
            Ensure-ScoopPackage git

            # A dry run intentionally does not install Git.
            if (-not $WhatIfPreference -and -not (Get-Command git -ErrorAction SilentlyContinue)) {
                throw "Git install completed but 'git' command is still not available. Restart your terminal and re-run."
            }
        }
    } else {
        Write-Info "[DryRun] Would install Git via Scoop before adding buckets."
    }

    if (-not (Get-Command scoop -ErrorAction SilentlyContinue)) {
        Write-Info "[DryRun] Scoop not present (expected). Would proceed with scoop installs after install."
    } else {
        # Buckets
        Ensure-ScoopBucket extras
        Ensure-ScoopBucket versions

        # Core tools
        Ensure-ScoopPackage nodejs
        Ensure-ScoopPackage ripgrep
        Ensure-ScoopPackage universal-ctags
        Ensure-ScoopPackage miniconda3
        Ensure-ScoopPackage vcredist2022
        Ensure-ScoopPackage 7zip

        # Neovim
        Ensure-ScoopPackage neovim
        Ensure-ScoopPackage neovim-qt

        # Lua language server (now in scoop)
        Ensure-ScoopPackage lua-language-server
    }

    # Language servers / python tooling
    Write-Info "Completed Scoop package phase; checking npm availability."
    if (Get-Command npm -ErrorAction SilentlyContinue) {
        Ensure-NpmGlobalPackage vim-language-server
        Ensure-NpmGlobalPackage bash-language-server
    } else {
        Write-Info "[DryRun] Would install npm globals: vim-language-server, bash-language-server (requires npm on PATH)."
        if (-not $WhatIfPreference) {
            Write-Warn "npm not found. If you just installed nodejs via scoop, restart your terminal and re-run."
        }
    }

    Write-Info "Completed npm phase; checking pip availability."
    if (Get-Command pip -ErrorAction SilentlyContinue) {
        Ensure-PipPackage @(
            "pynvim",
            "python-lsp-server[all]",
            "pylsp-mypy",
            "python-lsp-isort"
        )
    } else {
        Write-Info "[DryRun] Would install pip packages: pynvim, python-lsp-server[all], pylsp-mypy, python-lsp-isort (requires pip on PATH)."
        if (-not $WhatIfPreference) {
            Write-Warn "pip not found. If you're relying on miniconda3, ensure its shims are on PATH or open a new terminal."
        }
    }

    # stow-like: link AppData\Local\nvim -> current working dir (or -NvimTargetDir)
    Write-Info "Completed pip phase; checking configuration junction."
    Ensure-Junction -Link $NvimLink -Target $NvimTargetDir

    Write-Info "=== NVIM Windows setup complete ==="
}
catch {
    Write-Error "Setup failed: $($_.Exception.Message)"
    throw
}
 | Where-Object { $_.Name -eq 'neovim' })
    Assert-ExitCode -Action 'scoop list neovim' -ExitCode $LASTEXITCODE
    if ($current.Count -ne 1 -or -not $current[0].Version -or $current[0].Info -match 'Install failed|Global install' -or $current[0].Source -ne 'main') {
        throw 'Scoop did not report a healthy per-user Neovim installation from main.'
    }

    $info = scoop info main/neovim
    Assert-ExitCode -Action 'scoop info main/neovim' -ExitCode $LASTEXITCODE
    if ($info.Version -ne $current[0].Version) {
        throw "Neovim is not at the current Scoop main version. Installed: $($current[0].Version); Scoop reports: $($info.Version). Check for holds or a failed update."
    }

    $command = Get-Command nvim -ErrorAction Stop
    if ($command.CommandType -ne 'Application') {
        throw "nvim resolves to a $($command.CommandType), not an executable. Resolve the PATH or command shadowing explicitly."
    }
    $versionOutput = & $command.Source --version
    Assert-ExitCode -Action 'nvim --version' -ExitCode $LASTEXITCODE
    $versionLine = @($versionOutput)[0]
    if ($versionLine -notmatch '^NVIM v(?<Version>\d+\.\d+\.\d+)(\s|$)') {
        throw "Could not verify a stable Neovim version from $($command.Source): $versionLine"
    }
    if ($Matches.Version -ne $current[0].Version) {
        throw "PATH Neovim version ($($Matches.Version)) differs from Scoop ($($current[0].Version)). Executable: $($command.Source)"
    }
    Write-Info "Verified Neovim $($current[0].Version) matches current Scoop main metadata and PATH executable: $($command.Source)"
}

function Ensure-NpmGlobalPackage([string]$PackageName) {
    Assert-Command npm
    Write-Info "Checking npm global package: $PackageName (npm ls -g)"
    $list = npm ls -g --depth=0 --parseable
    Assert-ExitCode -Action 'npm ls -g' -ExitCode $LASTEXITCODE
    Write-Info "Completed npm package check: $PackageName"
    if ($list -and ($list | Select-String -Pattern "[\\/]$PackageName$" -Quiet)) {
        Write-Info "npm global already installed: $PackageName"
        return
    }

    Invoke-IfApproved -Action 'Install npm global' -Target $PackageName -Do {
        Write-Info "Running npm install -g $PackageName"
        npm install -g $PackageName
        Assert-ExitCode -Action "npm install -g $PackageName" -ExitCode $LASTEXITCODE
        Write-Info "Installed npm global: $PackageName"
    }
}

function Ensure-PipPackage([string[]]$Packages) {
    Assert-Command pip
    Write-Info "Inventorying installed Python distributions (pip list --format=json)"
    $json = pip --disable-pip-version-check list --format=json
    Assert-ExitCode -Action 'pip list' -ExitCode $LASTEXITCODE
    $installed = @(($json -join "`n") | ConvertFrom-Json)
    $names = @($installed | ForEach-Object { $_.name -replace '[-_.]+', '-' })

    foreach ($pkg in $Packages) {
        $baseName = ($pkg -replace '\[.*\]$', '') -replace '[-_.]+', '-'
        $hasExtras = $pkg -match '\[.*\]$'
        Write-Info "Checking pip requirement: $pkg"

        if ($baseName -in $names -and -not $hasExtras) {
            Write-Info "pip package already present: $baseName"
            continue
        }

        # An installed base distribution does not prove optional dependencies are present.
        # Let pip ensure the requested requirement without upgrading satisfied versions.
        Invoke-IfApproved -Action 'Ensure pip requirement' -Target $pkg -Do {
            Write-Info "Running pip install $pkg (no upgrade requested)"
            pip --disable-pip-version-check install $pkg
            Assert-ExitCode -Action "pip install $pkg" -ExitCode $LASTEXITCODE
            Write-Info "pip requirement satisfied: $pkg"
        }
    }
}

function Ensure-Junction([string]$Link, [string]$Target) {
    $resolvedTarget = (Resolve-Path -LiteralPath $Target).Path

    if (Test-Path -LiteralPath $Link) {
        $item = Get-Item -LiteralPath $Link -Force

        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            $linkType = $item.LinkType
            $existingTargets = @(@($item.Target) | Where-Object { $_ }) # Outer @() forces result as array incase of 1 element so .Count is always valid

            if ($linkType -eq 'Junction' -and $existingTargets.Count -gt 0) {
                $existing = (Resolve-Path -LiteralPath $existingTargets[0]).Path
                if ($existing -eq $resolvedTarget) {
                    Write-Info "Junction already correct: $Link -> $resolvedTarget"
                    return
                }

                if (-not $Force) {
                    throw "Junction exists but points elsewhere: $Link -> $existing (wanted $resolvedTarget). Use -Force to replace."
                }

                Invoke-IfApproved -Action 'Remove junction' -Target $Link -Do {
                    Remove-Item -LiteralPath $Link -Force
                    Write-Info "Removed existing junction: $Link"
                }
            } else {
                if (-not $Force) {
                    throw "Path exists and is not a junction we can manage safely: $Link (LinkType=$linkType). Use -Force to replace."
                }

                Invoke-IfApproved -Action 'Remove existing path' -Target $Link -Do {
                    Remove-Item -LiteralPath $Link -Recurse -Force
                    Write-Info "Removed existing path: $Link"
                }
            }
        } else {
            if (-not $Force) {
                throw "Path exists and is not a link: $Link. Use -Force to remove & replace."
            }

            Invoke-IfApproved -Action 'Remove existing non-link path' -Target $Link -Do {
                Remove-Item -LiteralPath $Link -Recurse -Force
                Write-Info "Removed existing path: $Link"
            }
        }
    }

    Invoke-IfApproved -Action 'Create junction' -Target "$Link -> $resolvedTarget" -Do {
        New-Item -ItemType Junction -Path $Link -Target $resolvedTarget | Out-Null
        Write-Info "Created junction: $Link -> $resolvedTarget"
    }
}

try {
    Write-Info "=== NVIM Windows setup start ==="
    Write-Info "NvimTargetDir: $NvimTargetDir"
    Write-Info "NvimLink:      $NvimLink"
    Write-Info "Force:         $Force"
    Write-Info "DryRun:        $DryRun"

    # Respect existing execution policy; this running script does not need to modify it.
    Write-Info "Effective PowerShell execution policy: $(Get-ExecutionPolicy)"

    Ensure-Scoop

    # Scoop uses Git to manage buckets. Install Git before adding any buckets.
    if (Get-Command scoop -ErrorAction SilentlyContinue) {
        if (Get-Command git -ErrorAction SilentlyContinue) {
            Write-Info "Git already available on PATH."
        } else {
            Ensure-ScoopPackage git

            # A dry run intentionally does not install Git.
            if (-not $WhatIfPreference -and -not (Get-Command git -ErrorAction SilentlyContinue)) {
                throw "Git install completed but 'git' command is still not available. Restart your terminal and re-run."
            }
        }
    } else {
        Write-Info "[DryRun] Would install Git via Scoop before adding buckets."
    }

    if (-not (Get-Command scoop -ErrorAction SilentlyContinue)) {
        Write-Info "[DryRun] Scoop not present (expected). Would proceed with scoop installs after install."
    } else {
        # Buckets
        Ensure-ScoopBucket extras
        Ensure-ScoopBucket versions

        # Core tools
        Ensure-ScoopPackage nodejs
        Ensure-ScoopPackage ripgrep
        Ensure-ScoopPackage universal-ctags
        Ensure-ScoopPackage miniconda3
        Ensure-ScoopPackage vcredist2022
        Ensure-ScoopPackage 7zip

        # Neovim
        Ensure-ScoopPackage neovim
        Ensure-ScoopPackage neovim-qt

        # Lua language server (now in scoop)
        Ensure-ScoopPackage lua-language-server
    }

    # Language servers / python tooling
    Write-Info "Completed Scoop package phase; checking npm availability."
    if (Get-Command npm -ErrorAction SilentlyContinue) {
        Ensure-NpmGlobalPackage vim-language-server
        Ensure-NpmGlobalPackage bash-language-server
    } else {
        Write-Info "[DryRun] Would install npm globals: vim-language-server, bash-language-server (requires npm on PATH)."
        if (-not $WhatIfPreference) {
            Write-Warn "npm not found. If you just installed nodejs via scoop, restart your terminal and re-run."
        }
    }

    Write-Info "Completed npm phase; checking pip availability."
    if (Get-Command pip -ErrorAction SilentlyContinue) {
        Ensure-PipPackage @(
            "pynvim",
            "python-lsp-server[all]",
            "pylsp-mypy",
            "python-lsp-isort"
        )
    } else {
        Write-Info "[DryRun] Would install pip packages: pynvim, python-lsp-server[all], pylsp-mypy, python-lsp-isort (requires pip on PATH)."
        if (-not $WhatIfPreference) {
            Write-Warn "pip not found. If you're relying on miniconda3, ensure its shims are on PATH or open a new terminal."
        }
    }

    # stow-like: link AppData\Local\nvim -> current working dir (or -NvimTargetDir)
    Write-Info "Completed pip phase; checking configuration junction."
    Ensure-Junction -Link $NvimLink -Target $NvimTargetDir

    Write-Info "=== NVIM Windows setup complete ==="
}
catch {
    Write-Error "Setup failed: $($_.Exception.Message)"
    throw
}
