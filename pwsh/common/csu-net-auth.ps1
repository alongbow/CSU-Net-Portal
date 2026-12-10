$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

$HomeDir = $HOME
$ConfigPath = if ($env:CONFIG_FILE) { $env:CONFIG_FILE } else { Join-Path $HomeDir ".config\csu-net-auth\config.ps1" }
$DataDir = if ($env:DATA_DIR) { $env:DATA_DIR } else { Join-Path $HomeDir ".local\share\csu-net-auth" }
$LogFile = if ($env:LOG_FILE) { $env:LOG_FILE } else { Join-Path $DataDir "csu-net-auth.log" }
$LogToStdout = if ($env:LOG_TO_STDOUT) { $env:LOG_TO_STDOUT } else { "1" }
$LogMaxBytes = if ($env:LOG_MAX_BYTES) { [int]$env:LOG_MAX_BYTES } else { 1048576 }

$USERNAME = ""
$PASSWORD = ""
$TYPE = "1"
$BIND_INTERFACE = ""
$CHECK_INTERVAL = 10

if (Test-Path -LiteralPath $ConfigPath) {
    . $ConfigPath
}

if (-not $CHECK_INTERVAL -or [int]$CHECK_INTERVAL -lt 3) {
    $CHECK_INTERVAL = 10
}

$NetSuffixMap = @{
    "1" = "cmccn"
    "2" = "unicomn"
    "3" = "telecomn"
    "4" = ""
}

function Get-TimeStamp {
    Get-Date -Format "yyyy-MM-dd HH:mm:ss"
}

function Get-LogColor {
    param([string]$Message)

    switch -Wildcard ($Message) {
        "Network up" { return "Green" }
        "Network down" { return "Red" }
        "Triggering authentication..." { return "Yellow" }
        "Login successful:*" { return "Green" }
        "Login failed:*" { return "Red" }
        "Start monitoring*" { return "Cyan" }
        "Authenticating as:*" { return "DarkCyan" }
        default { return "" }
    }
}

function Initialize-LogFile {
    if (-not (Test-Path -LiteralPath $DataDir)) {
        New-Item -ItemType Directory -Path $DataDir -Force | Out-Null
    }
    if (-not (Test-Path -LiteralPath $LogFile)) {
        New-Item -ItemType File -Path $LogFile -Force | Out-Null
    }
}

function Rotate-LogIfNeeded {
    if (-not (Test-Path -LiteralPath $LogFile)) {
        return
    }

    if ((Get-Item -LiteralPath $LogFile).Length -ge $LogMaxBytes) {
        Move-Item -LiteralPath $LogFile -Destination "$LogFile.1" -Force
        New-Item -ItemType File -Path $LogFile -Force | Out-Null
    }
}

function Write-Log {
    param([string]$Message)

    $line = "[$(Get-TimeStamp)] $Message"
    if ($LogToStdout -eq "1") {
        $color = Get-LogColor -Message $Message
        if ($color) {
            Write-Host $line -ForegroundColor $color
        } else {
            Write-Host $line
        }
    }
    Rotate-LogIfNeeded
    Add-Content -Path $LogFile -Value $line -Encoding UTF8
}

function Test-Config {
    if ([string]::IsNullOrWhiteSpace($USERNAME) -or [string]::IsNullOrWhiteSpace($PASSWORD)) {
        throw "Missing USERNAME or PASSWORD in $ConfigPath"
    }

    if ([string]$TYPE -notin @("1", "2", "3", "4")) {
        throw "TYPE must be one of 1, 2, 3, 4 in $ConfigPath (got '$TYPE')"
    }
}

function Get-UserAccount {
    $suffix = $NetSuffixMap[[string]$TYPE]
    if ($suffix) {
        return "$USERNAME@$suffix"
    }
    return $USERNAME
}

function Test-IsVirtualAdapter {
    param(
        [string]$Name,
        [string]$Description
    )

    $pattern = '(?i)(Meta|Clash|Mihomo|Wintun|Sing-?box|vEthernet|Hyper-V|VMware|VirtualBox|Tailscale|ZeroTier|WireGuard|OpenVPN|Loopback|Bluetooth|Npcap|TAP-Windows|TUN\b)'
    return ($Name -match $pattern) -or ($Description -match $pattern)
}

function Test-IsUsablePhysicalIPv4 {
    param([string]$IPAddress)

    if ([string]::IsNullOrWhiteSpace($IPAddress)) { return $false }
    if ($IPAddress -notmatch '^\d{1,3}(\.\d{1,3}){3}$') { return $false }
    # 排除回环、APIPA 与 Clash/Mihomo TUN/Fake-IP 保留段 (198.18.0.0/15)
    if ($IPAddress -like '127.*' -or $IPAddress -like '169.254.*' -or $IPAddress -like '198.18.*' -or $IPAddress -like '198.19.*') {
        return $false
    }
    return $true
}

function Get-PhysicalBindIP {
    if (-not [string]::IsNullOrWhiteSpace($env:CSU_BIND_IP)) {
        if ($env:CSU_BIND_IP -eq "none") { return "" }
        return $env:CSU_BIND_IP.Trim()
    }

    if (-not [string]::IsNullOrWhiteSpace($BIND_INTERFACE)) {
        $target = $BIND_INTERFACE.Trim()
        if ($target -eq "none") { return "" }
        if (Test-IsUsablePhysicalIPv4 -IPAddress $target) { return $target }

        try {
            $addr = Get-NetIPAddress -InterfaceAlias $target -AddressFamily IPv4 -ErrorAction Stop |
                Where-Object { Test-IsUsablePhysicalIPv4 -IPAddress $_.IPAddress } |
                Select-Object -First 1
            if ($addr) { return $addr.IPAddress }
        } catch {
            return ""
        }
        return ""
    }

    try {
        if (-not (Get-Command Get-NetAdapter -ErrorAction SilentlyContinue)) {
            return ""
        }

        $physicalAdapters = @(Get-NetAdapter -ErrorAction Stop | Where-Object {
            $_.Status -eq 'Up' -and -not (Test-IsVirtualAdapter -Name $_.Name -Description $_.InterfaceDescription)
        })
        if ($physicalAdapters.Count -eq 0) { return "" }

        $defaultRoutes = @(Get-NetRoute -AddressFamily IPv4 -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue)
        $candidates = @()

        foreach ($adapter in $physicalAdapters) {
            $ips = @(Get-NetIPAddress -InterfaceIndex $adapter.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue |
                Where-Object { Test-IsUsablePhysicalIPv4 -IPAddress $_.IPAddress })
            if ($ips.Count -eq 0) { continue }

            $route = $defaultRoutes | Where-Object { $_.InterfaceIndex -eq $adapter.ifIndex } | Select-Object -First 1
            $hasGateway = ($null -ne $route)
            $metric = if ($hasGateway) { [int]$route.RouteMetric + [int]$route.InterfaceMetric } else { 999999 }

            $candidates += [PSCustomObject]@{
                IP         = $ips[0].IPAddress
                HasGateway = $hasGateway
                Metric     = $metric
                Name       = $adapter.Name
            }
        }

        if ($candidates.Count -eq 0) { return "" }

        $best = $candidates | Sort-Object @{ Expression = { -not $_.HasGateway } }, Metric | Select-Object -First 1
        return $best.IP
    } catch {
        return ""
    }
}

function Get-CurlBypassArgs {
    param([string]$BindIP = "")

    $curlArgs = @("--noproxy", "*")
    if (-not [string]::IsNullOrWhiteSpace($BindIP)) {
        $curlArgs += @("--interface", $BindIP)
    }
    return $curlArgs
}

function Test-Online {
    param([string]$BindIP = "")

    if ([string]::IsNullOrWhiteSpace($BindIP)) {
        $BindIP = Get-PhysicalBindIP
    }
    $bypassArgs = Get-CurlBypassArgs -BindIP $BindIP

    # 直连国内公共 DoH 纯 IP + HTTPS（严格校验证书，不加 -k）：
    # 1. 不触发 DNS 解析，彻底绕过 Clash Fake-IP (198.18.x.x)
    # 2. 绑定物理网卡 IP 并禁用代理，绕过 Clash TUN 虚拟网卡与全局模式
    # 3. 校园网断网时 Dr.COM 无法伪造 223.5.5.5 的 TLS 证书，不会误判
    $probes = @(
        "https://223.5.5.5/resolve?name=www.baidu.com&type=A",
        "https://223.6.6.6/resolve?name=www.baidu.com&type=A"
    )

    foreach ($probeUrl in $probes) {
        try {
            $response = & curl.exe @bypassArgs -fsS --connect-timeout 3 --max-time 5 $probeUrl 2>$null
            if ($LASTEXITCODE -eq 0 -and ($response -match '"Status"\s*:\s*0')) {
                return $true
            }
        } catch {
            continue
        }
    }

    return $false
}

function Get-LoginResponseMessage {
    param([string]$Response)

    if ([string]::IsNullOrWhiteSpace($Response)) {
        return @{ Success = $false; Message = "empty response" }
    }

    try {
        $data = $Response | ConvertFrom-Json -ErrorAction Stop
    } catch {
        return @{ Success = $false; Message = $Response }
    }

    $message = if ($null -ne $data.msg) { [string]$data.msg } else { "" }

    if ([string]$data.result -eq "1") {
        if ([string]::IsNullOrWhiteSpace($message)) { $message = "Login successful" }
        return @{ Success = $true; Message = $message }
    }

    if ([string]::IsNullOrWhiteSpace($message)) { $message = $Response }
    return @{ Success = $false; Message = $message }
}

function Invoke-Login {
    param([string]$BindIP = "")

    if ([string]::IsNullOrWhiteSpace($BindIP)) {
        $BindIP = Get-PhysicalBindIP
    }
    $bypassArgs = Get-CurlBypassArgs -BindIP $BindIP
    $userAccount = Get-UserAccount
    $url = "https://10.1.1.1:802/eportal/portal/login"

    $bindInfo = if ($BindIP) { " via $BindIP" } else { "" }
    Write-Log "Authenticating as: $userAccount$bindInfo"
    try {
        $response = & curl.exe @bypassArgs -k -fsS --connect-timeout 5 --max-time 10 -G $url `
            --data-urlencode "user_account=$userAccount" `
            --data-urlencode "user_password=$PASSWORD" 2>&1
    } catch {
        $response = $_.Exception.Message
    }

    $parsed = Get-LoginResponseMessage -Response (($response | ForEach-Object { [string]$_ }) -join "`n").Trim()
    if ($parsed.Success) {
        Write-Log "Login successful: $($parsed.Message)"
    } else {
        Write-Log "Login failed: $($parsed.Message)"
    }
}

# CSU_TESTING=1 时只加载函数，不进主循环。
if ($env:CSU_TESTING -ne "1") {
    if (-not (Get-Command curl.exe -ErrorAction SilentlyContinue)) {
        throw "curl.exe not found. Windows 10 1803+ is required."
    }

    Test-Config
    Initialize-LogFile
    Write-Log "Start monitoring network status (every ${CHECK_INTERVAL}s)..."
    $LastStatus = ""
    $LastBindIP = ""

    while ($true) {
        $CurrentBindIP = Get-PhysicalBindIP
        if ($CurrentBindIP -ne $LastBindIP) {
            if ($CurrentBindIP) {
                Write-Log "Direct physical bind IP: $CurrentBindIP"
            } else {
                Write-Log "Direct physical bind IP: <none> (fallback to default route)"
            }
            $LastBindIP = $CurrentBindIP
        }

        if (Test-Online -BindIP $CurrentBindIP) {
            $CurrentStatus = "up"
            if ($LastStatus -ne $CurrentStatus) {
                Write-Log "Network up"
                $LastStatus = $CurrentStatus
            }
        } else {
            $CurrentStatus = "down"
            if ($LastStatus -ne $CurrentStatus) {
                Write-Log "Network down"
                $LastStatus = $CurrentStatus
            }
            Write-Log "Triggering authentication..."
            Invoke-Login -BindIP $CurrentBindIP
        }

        Start-Sleep -Seconds $CHECK_INTERVAL
    }
}
