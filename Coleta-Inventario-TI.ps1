# Solicita identificação patrimonial e localização no momento da coleta
$AssetTag = Read-Host "Digite a Etiqueta Patrimonial (ex: VOC-NB-001)"
$Localizacao = Read-Host "Digite o Local/Bancada (ex: Lab 01 - Bancada 03)"
$Custodiante = Read-Host "Digite o Custodiante Atual (ex: Lab 01 ou Nome do Instrutor)"

# Salva na pasta Downloads do computador atual (funciona sem pendrive)
$OutputDir = Join-Path -Path $env:USERPROFILE -ChildPath "Downloads\Inventario_Vocacao"
if (-not (Test-Path $OutputDir)) {
    New-Item -ItemType Directory -Path $OutputDir | Out-Null
}

Write-Host "Coletando telemetria de hardware e sistema de $AssetTag..." -ForegroundColor Cyan

# Coleta via CIM/WMI
$CS = Get-CimInstance -ClassName Win32_ComputerSystem
$BIOS = Get-CimInstance -ClassName Win32_BIOS
$CSP = Get-CimInstance -ClassName Win32_ComputerSystemProduct
$CPU = Get-CimInstance -ClassName Win32_Processor | Select-Object -First 1
$OS = Get-CimInstance -ClassName Win32_OperatingSystem
$Disks = Get-CimInstance -ClassName Win32_DiskDrive
$PhysicalDisks = Get-PhysicalDisk -ErrorAction SilentlyContinue

# Cálculo de RAM e Armazenamento
$RamGB = [math]::Round($CS.TotalPhysicalMemory / 1GB, 0)
$DiskGB = [math]::Round(($Disks | Measure-Object -Property Size -Sum).Sum / 1GB, 0)
$TipoDisco = if ($PhysicalDisks) { ($PhysicalDisks.MediaType | Select-Object -Unique) -join "/" } else { "SSD/HDD" }

# Endereços MAC (Wi-Fi e Ethernet)
$NetAdapters = Get-NetAdapter -Physical -ErrorAction SilentlyContinue
$MacWiFi = ($NetAdapters | Where-Object { $_.Name -match "Wi-Fi|Wireless|WLAN" } | Select-Object -First 1).MacAddress
$MacCabo = ($NetAdapters | Where-Object { $_.Name -match "Ethernet|LAN" } | Select-Object -First 1).MacAddress

# Verificação de Segurança (BitLocker e TPM)
$BitLocker = Get-BitLockerVolume -MountPoint "C:" -ErrorAction SilentlyContinue
$StatusBitLocker = if ($BitLocker) { "$($BitLocker.ProtectionStatus) ($($BitLocker.VolumeStatus))" } else { "Nao Disponivel/Verificar" }
$TPM = Get-Tpm -ErrorAction SilentlyContinue
$StatusTPM = if ($TPM -and $TPM.TpmPresent) { "TPM Ativo" } else { "Sem TPM" }

# Monta objeto alinhado às colunas da aba CMDB_Hardware
$HardwareInfo = [PSCustomObject]@{
    Asset_Tag                 = $AssetTag.ToUpper()
    Tipo_Ativo                = if ($CS.PCSystemType -eq 2) { "Notebook Lab" } else { "Desktop Lab" }
    Localizacao               = $Localizacao
    Status_Ciclo_Vida         = "Em Produção"
    Custodiante_Atual         = $Custodiante
    Hostname                  = $env:COMPUTERNAME
    Fabricante                = $CS.Manufacturer.Trim()
    Modelo                    = $CS.Model.Trim()
    Numero_Serie_BIOS         = $BIOS.SerialNumber.Trim()
    UUID_Placa_Mae            = $CSP.UUID
    Processador_CPU           = $CPU.Name.Trim()
    Memoria_RAM_GB            = $RamGB
    Armazenamento_GB          = $DiskGB
    Tipo_Disco                = $TipoDisco
    Sistema_Operacional       = $OS.Caption.Trim()
    Versao_SO                 = $OS.Version
    Build_SO                  = $OS.BuildNumber
    Endereco_MAC_WiFi         = $MacWiFi
    Endereco_MAC_Cabo         = $MacCabo
    Status_BitLocker_Seguranca= "$StatusBitLocker | $StatusTPM"
    Usuario_Logado_Coleta     = $env:USERNAME
    Data_Ultima_Coleta_PS     = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
}

# Exporta CSV individual de Hardware (identificado pela etiqueta e hostname)
$HardwareCsvPath = Join-Path -Path $OutputDir -ChildPath "HW_$($AssetTag.ToUpper())_$($env:COMPUTERNAME).csv"
$HardwareInfo | Export-Csv -Path $HardwareCsvPath -NoTypeInformation -Encoding UTF8

# Coleta de Softwares Instalados (Registro 64-bit e 32-bit)
Write-Host "Coletando lista de softwares instalados..." -ForegroundColor Cyan
$RegPaths = @(
    "HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*",
    "HKLM:\Software\Wow6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*"
)

$Softwares = Get-ItemProperty $RegPaths -ErrorAction SilentlyContinue |
    Where-Object { $_.DisplayName -and $_.DisplayName -notmatch "^Update for|^Security Update|^KB\d+" } |
    Select-Object @{Name="Asset_Tag"; Expression={$AssetTag.ToUpper()}},
                  @{Name="Hostname"; Expression={$env:COMPUTERNAME}},
                  @{Name="Nome_Software"; Expression={$_.DisplayName.Trim()}},
                  @{Name="Versao"; Expression={$_.DisplayVersion}},
                  @{Name="Fabricante"; Expression={$_.Publisher}},
                  @{Name="Data_Instalacao"; Expression={$_.InstallDate}},
                  @{Name="Data_Coleta"; Expression={(Get-Date -Format "yyyy-MM-dd")}} |
    Sort-Object Nome_Software -Unique

$SoftwareCsvPath = Join-Path -Path $OutputDir -ChildPath "SW_$($AssetTag.ToUpper())_$($env:COMPUTERNAME).csv"
$Softwares | Export-Csv -Path $SoftwareCsvPath -NoTypeInformation -Encoding UTF8

Write-Host "`nColeta concluída! Abrindo pasta com os arquivos..." -ForegroundColor Green
explorer.exe $OutputDir
