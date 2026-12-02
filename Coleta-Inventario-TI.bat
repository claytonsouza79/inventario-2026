@echo off
setlocal EnableExtensions EnableDelayedExpansion
chcp 65001 >nul
title Coleta de Inventario de TI - Vocacao (versao BAT, sem PowerShell)

rem ============================================================
rem  Coleta de inventario de TI - Vocacao
rem  Versao BAT (nao usa PowerShell). Usa: wmic, reg, getmac, manage-bde
rem  Gera os mesmos CSVs do script .ps1, com as mesmas colunas:
rem    HW_<ETIQUETA>_<HOSTNAME>.csv  (aba CMDB_Hardware)
rem    SW_<ETIQUETA>_<HOSTNAME>.csv  (inventario de software)
rem  IMPORTANTE: manter este arquivo salvo em UTF-8 (sem BOM).
rem ============================================================

echo ============================================================
echo   COLETA DE INVENTARIO DE TI - VOCACAO  (versao BAT)
echo ============================================================
echo.

rem --- Verificacoes iniciais ---
set "NOWMIC="
where wmic >nul 2>&1
if errorlevel 1 set "NOWMIC=1"

set "ISADMIN="
fsutil dirty query %systemdrive% >nul 2>&1
if not errorlevel 1 set "ISADMIN=1"

if defined NOWMIC echo [ATENCAO] WMIC nao encontrado - a coleta sera limitada ao que o registro permite.
if defined NOWMIC echo           Para habilitar: DISM /Online /Add-Capability /CapabilityName:WMIC~~~~
if not defined ISADMIN echo [ATENCAO] Sem privilegio de administrador - BitLocker e TPM nao serao lidos.
if not defined ISADMIN echo           Para coleta completa: botao direito no .bat - Executar como administrador.
echo.

rem --- Identificacao patrimonial e localizacao ---
:ASK_TAG
set "ASSET="
set /p "ASSET=Digite a Etiqueta Patrimonial (ex: VOC-NB-001): "
if not defined ASSET goto ASK_TAG
set "LOCALIZ="
set /p "LOCALIZ=Digite o Local/Bancada (ex: Lab 01 - Bancada 03): "
set "CUST="
set /p "CUST=Digite o Custodiante Atual (ex: Lab 01 ou Nome do Instrutor): "

rem Normaliza entradas: tira espacos nas pontas, troca aspas e deixa a etiqueta em maiusculas
for %%V in (ASSET LOCALIZ CUST) do (
    call :q %%V
    call :trim %%V
)
for %%L in (A B C D E F G H I J K L M N O P Q R S T U V W X Y Z) do set "ASSET=!ASSET:%%L=%%L!"

rem Versao da etiqueta segura para nome de arquivo
set "FKEY=!ASSET: =_!"
set "FKEY=!FKEY:/=-!"
set "FKEY=!FKEY:\=-!"
set "FKEY=!FKEY::=-!"

rem --- Pasta de saida (Downloads do usuario atual) ---
set "OUTDIR=%USERPROFILE%\Downloads\Inventario_Vocacao"
if not exist "%OUTDIR%" mkdir "%OUTDIR%"

echo.
echo Coletando telemetria de hardware e sistema de !ASSET! ...

rem --- Coleta via WMIC ---
call :wm computersystem Manufacturer FAB
call :wm computersystem Model MODELO
call :wm computersystem PCSystemType PCTYPE
call :wm computersystem TotalPhysicalMemory RAMBYTES
call :wm bios SerialNumber SERIAL
call :wm csproduct UUID UUID
call :wm cpu Name CPUNAME
call :wm os Caption OSCAP
call :wm os Version OSVER
call :wm os BuildNumber OSBUILD
call :wm os LocalDateTime LDT

rem --- Fallbacks pelo registro (caso o WMIC falhe ou nao exista) ---
if not defined FAB call :regval "HKLM\HARDWARE\DESCRIPTION\System\BIOS" SystemManufacturer FAB
if not defined MODELO call :regval "HKLM\HARDWARE\DESCRIPTION\System\BIOS" SystemProductName MODELO
if not defined CPUNAME call :regval "HKLM\HARDWARE\DESCRIPTION\System\CentralProcessor\0" ProcessorNameString CPUNAME
if not defined OSCAP call :regval "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion" ProductName OSCAP
if not defined OSBUILD call :regval "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion" CurrentBuildNumber OSBUILD
if not defined OSVER for /f "tokens=2 delims=[]" %%A in ('ver') do for %%T in (%%A) do set "OSVER=%%T"
if defined NOWMIC if defined OSBUILD if !OSBUILD! GEQ 22000 set "OSCAP=!OSCAP:Windows 10=Windows 11!"
if defined NOWMIC if defined OSCAP set "OSCAP=Microsoft !OSCAP!"

rem --- Tipo do ativo (1 e 3 = desktop/workstation; demais = notebook) ---
set "TIPOATIVO=Notebook Lab"
if "!PCTYPE!"=="1" set "TIPOATIVO=Desktop Lab"
if "!PCTYPE!"=="3" set "TIPOATIVO=Desktop Lab"

rem --- Memoria RAM em GB (bytes -> MB -> GiB, sem estourar 32 bits) ---
set "RAMGB=0"
set "RAMMB="
if defined RAMBYTES set "RAMMB=!RAMBYTES:~0,-6!"
if defined RAMMB set /a "RAMGB=(RAMMB*9313+5000000)/10000000"

rem --- Armazenamento em GB (soma dos discos fixos; se nenhum, soma todos) ---
set "DISKMB=0"
for /f "usebackq tokens=2 delims==" %%S in (`wmic diskdrive where "MediaType='Fixed hard disk media'" get Size /value 2^>nul ^| find "="`) do for /f "delims=" %%Z in ("%%S") do call :addsize %%Z
if "!DISKMB!"=="0" for /f "usebackq tokens=2 delims==" %%S in (`wmic diskdrive get Size /value 2^>nul ^| find "="`) do for /f "delims=" %%Z in ("%%S") do call :addsize %%Z
set /a "DISKU=DISKMB/100"
set /a "DISKGB=(DISKU*9313+50000)/100000"

rem --- Tipo de disco (MSFT_PhysicalDisk: 3=HDD, 4=SSD) ---
set "HASSSD="
set "HASHDD="
for /f "usebackq tokens=2 delims==" %%M in (`wmic /namespace:\\root\microsoft\windows\storage path MSFT_PhysicalDisk get MediaType /value 2^>nul ^| find "="`) do for /f "delims=" %%Z in ("%%M") do (
    if "%%Z"=="4" set "HASSSD=1"
    if "%%Z"=="3" set "HASHDD=1"
)
set "TIPODISCO="
if defined HASSSD set "TIPODISCO=SSD"
if defined HASHDD if defined TIPODISCO set "TIPODISCO=!TIPODISCO!/HDD"
if defined HASHDD if not defined TIPODISCO set "TIPODISCO=HDD"
if not defined TIPODISCO call :wm diskdrive Model DISKMODEL
if not defined TIPODISCO set "TIPODISCO=Nao identificado - modelo: !DISKMODEL!"

rem --- Enderecos MAC (Wi-Fi e Ethernet) ---
set "MACWIFI="
set "MACCABO="
for /f "usebackq tokens=1-3 delims=," %%A in (`getmac /v /fo csv /nh 2^>nul`) do call :chkmac "%%~A %%~B" "%%~C"

rem --- Seguranca: BitLocker e TPM (exigem administrador) ---
set "BLPROT="
set "BLCONV="
set "TPMVAL="
if defined ISADMIN (
    for /f "tokens=2 delims=:" %%A in ('manage-bde -status C: 2^>nul ^| findstr /i /c:"Protection Status" /c:"Status da Prote"') do for /f "tokens=*" %%Z in ("%%A") do set "BLPROT=%%Z"
    for /f "tokens=2 delims=:" %%A in ('manage-bde -status C: 2^>nul ^| findstr /i /c:"Conversion Status" /c:"Status da Convers"') do for /f "tokens=*" %%Z in ("%%A") do set "BLCONV=%%Z"
    for /f "usebackq tokens=2 delims==" %%A in (`wmic /namespace:\\root\cimv2\security\microsofttpm path win32_tpm get IsEnabled_InitialValue /value 2^>nul ^| find "="`) do for /f "delims=" %%Z in ("%%A") do set "TPMVAL=%%Z"
)
set "STATUSBL=Nao Disponivel/Verificar"
if defined BLPROT set "STATUSBL=!BLPROT! (!BLCONV!)"
if not defined ISADMIN set "STATUSBL=Nao verificado - sem administrador"
set "STATUSTPM=Sem TPM"
if /i "!TPMVAL!"=="TRUE" set "STATUSTPM=TPM Ativo"
if not defined ISADMIN set "STATUSTPM=TPM nao verificado"

rem --- Data/hora da coleta ---
if defined LDT (
    set "DATAHORA=!LDT:~0,4!-!LDT:~4,2!-!LDT:~6,2! !LDT:~8,2!:!LDT:~10,2!:!LDT:~12,2!"
    set "DATAHOJE=!LDT:~0,4!-!LDT:~4,2!-!LDT:~6,2!"
) else (
    set "DATAHORA=%date% %time%"
    set "DATAHOJE=%date%"
)

rem --- Limpeza dos campos coletados ---
for %%V in (FAB MODELO SERIAL UUID CPUNAME OSCAP OSVER OSBUILD MACWIFI MACCABO TIPODISCO) do (
    call :q %%V
    call :trim %%V
)

if not defined SERIAL echo [AVISO] Numero de serie nao retornado pela BIOS.
if not defined MODELO echo [AVISO] Modelo nao retornado.

rem --- Grava CSV de hardware (mesmas colunas da aba CMDB_Hardware) ---
set "HWBODY=%TEMP%\hw_body_%RANDOM%.tmp"
set "HWCSV=%OUTDIR%\HW_!FKEY!_%COMPUTERNAME%.csv"
> "%HWBODY%" echo "Asset_Tag","Tipo_Ativo","Localizacao","Status_Ciclo_Vida","Custodiante_Atual","Hostname","Fabricante","Modelo","Numero_Serie_BIOS","UUID_Placa_Mae","Processador_CPU","Memoria_RAM_GB","Armazenamento_GB","Tipo_Disco","Sistema_Operacional","Versao_SO","Build_SO","Endereco_MAC_WiFi","Endereco_MAC_Cabo","Status_BitLocker_Seguranca","Usuario_Logado_Coleta","Data_Ultima_Coleta_PS"
>> "%HWBODY%" echo "!ASSET!","!TIPOATIVO!","!LOCALIZ!","Em Produção","!CUST!","%COMPUTERNAME%","!FAB!","!MODELO!","!SERIAL!","!UUID!","!CPUNAME!","!RAMGB!","!DISKGB!","!TIPODISCO!","!OSCAP!","!OSVER!","!OSBUILD!","!MACWIFI!","!MACCABO!","!STATUSBL! | !STATUSTPM!","%USERNAME%","!DATAHORA!"
call :finalize "%HWBODY%" "%HWCSV%"

rem --- Coleta de softwares instalados (registro 64-bit e 32-bit) ---
echo Coletando lista de softwares instalados... (pode levar um minuto)
set "SWBODY=%TEMP%\sw_body_%RANDOM%.tmp"
set "SWCSV=%OUTDIR%\SW_!FKEY!_%COMPUTERNAME%.csv"
> "%SWBODY%" echo "Asset_Tag","Hostname","Nome_Software","Versao","Fabricante","Data_Instalacao","Data_Coleta"
for %%R in ("HKLM\Software\Microsoft\Windows\CurrentVersion\Uninstall" "HKLM\Software\Wow6432Node\Microsoft\Windows\CurrentVersion\Uninstall") do (
    for /f "delims=" %%K in ('reg query %%R 2^>nul') do call :sw "%%K"
)
set "SWN=0"
for /f %%N in ('find /c /v "" ^< "%SWBODY%"') do set /a "SWN=%%N-1"
call :finalize "%SWBODY%" "%SWCSV%"

echo.
echo ============================================================
echo  Coleta concluida!
echo    Hardware : !HWCSV!
echo    Software : !SWCSV!  -  !SWN! itens
echo ============================================================
echo Abrindo a pasta com os arquivos...
explorer "%OUTDIR%"
echo.
pause
endlocal
exit /b 0


rem ============================================================
rem  SUBROTINAS
rem ============================================================

:wm
rem Uso: call :wm <alias> <propriedade> <variavel>   (guarda o primeiro valor)
set "%~3="
if defined NOWMIC exit /b 0
for /f "tokens=2 delims==" %%A in ('wmic %~1 get %~2 /value 2^>nul ^| find "="') do (
    for /f "delims=" %%Z in ("%%A") do (
        if not defined %~3 set "%~3=%%Z"
    )
)
exit /b 0

:regval
rem Uso: call :regval "<chave>" <valor> <variavel>
for /f "tokens=2,*" %%A in ('reg query "%~1" /v %~2 2^>nul ^| find "REG_"') do set "%~3=%%B"
exit /b 0

:addsize
rem Soma o tamanho (bytes) em MB, descartando os 6 ultimos digitos
set "SZ=%~1"
if "!SZ:~6!"=="" exit /b 0
set "SZ=!SZ:~0,-6!"
set /a "DISKMB+=SZ"
exit /b 0

:chkmac
rem %1 = "nome da conexao + adaptador"   %2 = "MAC"
set "CN=%~1"
set "MAC=%~2"
if not "!MAC:~2,1!"=="-" exit /b 0
echo(!CN!| findstr /i /c:"Virtual" /c:"Bluetooth" /c:"VMware" /c:"Hyper-V" /c:"VPN" /c:"TAP-" /c:"Loopback" >nul
if not errorlevel 1 exit /b 0
echo(!CN!| findstr /i /c:"Wi-Fi" /c:"Wireless" /c:"WLAN" /c:"802.11" >nul
if not errorlevel 1 (
    if not defined MACWIFI set "MACWIFI=!MAC!"
    exit /b 0
)
echo(!CN!| findstr /i /c:"Ethernet" /c:"LAN" >nul
if not errorlevel 1 (
    if not defined MACCABO set "MACCABO=!MAC!"
)
exit /b 0

:trim
rem Remove espacos no inicio e no fim de uma variavel
if not defined %~1 exit /b 0
for /f "tokens=* delims= " %%A in ("!%~1!") do set "%~1=%%A"
:trim_loop
if not defined %~1 exit /b 0
if "!%~1:~-1!"==" " (
    set "%~1=!%~1:~0,-1!"
    goto trim_loop
)
exit /b 0

:q
rem Troca aspas duplas por simples (para nao quebrar o CSV)
if not defined %~1 exit /b 0
set "%~1=!%~1:"='!"
exit /b 0

:sw
rem Le uma chave Uninstall e grava uma linha no CSV de software
setlocal DisableDelayedExpansion
set "KEY=%~1"
if /i not "%KEY:~0,4%"=="HKEY" endlocal & exit /b 0
set "NAME="
set "VER="
set "PUB="
set "IDATE="
for /f "tokens=1,2,*" %%A in ('reg query "%KEY%" 2^>nul') do (
    if /i "%%A"=="DisplayName" set "NAME=%%C"
    if /i "%%A"=="DisplayVersion" set "VER=%%C"
    if /i "%%A"=="Publisher" set "PUB=%%C"
    if /i "%%A"=="InstallDate" set "IDATE=%%C"
)
if not defined NAME endlocal & exit /b 0
setlocal EnableDelayedExpansion
echo(!NAME!| findstr /i /r /c:"^Update for" /c:"^Security Update" /c:"^KB[0-9]" >nul
if not errorlevel 1 exit /b 0
set "NAME=!NAME:"='!"
set "VER=!VER:"='!"
set "PUB=!PUB:"='!"
>> "%SWBODY%" echo "!ASSET!","%COMPUTERNAME%","!NAME!","!VER!","!PUB!","!IDATE!","!DATAHOJE!"
exit /b 0

:finalize
rem Uso: call :finalize "<corpo.tmp>" "<destino.csv>"  - acrescenta BOM UTF-8 (Excel abre com acentos)
set "BOM=%TEMP%\bom_utf8.bin"
if not exist "%BOM%" (
    > "%TEMP%\bom_hex.txt" echo EF BB BF
    certutil -f -decodehex "%TEMP%\bom_hex.txt" "%BOM%" >nul 2>&1
    del "%TEMP%\bom_hex.txt" >nul 2>&1
)
if exist "%BOM%" for %%F in ("%BOM%") do if not "%%~zF"=="3" del "%BOM%" >nul 2>&1
if exist "%BOM%" (
    copy /b /y "%BOM%"+"%~1" "%~2" >nul
) else (
    copy /y "%~1" "%~2" >nul
)
del "%~1" >nul 2>&1
exit /b 0
