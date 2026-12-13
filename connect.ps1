# Подключение ноутбука (Windows) к серверу разработки MORФEUS (dev-vibe).
#
# Запуск в PowerShell — строкой из сообщения администратора:
#   & ([scriptblock]::Create((irm https://raw.githubusercontent.com/morfeus-team/connect/main/connect.ps1))) <устройство> <логин-github>
#
# Что делает (повторный запуск безопасен: сделанное пропускается):
#   1. SSH-ключ %USERPROFILE%\.ssh\id_ed25519_dev_vibe и запись «Host dev-vibe» в .ssh\config;
#   2. публичный ключ — в буфер обмена, открывает страницу GitHub для его добавления и ждёт,
#      пока ключ появится в аккаунте (сервер берёт ключи оттуда);
#   3. ждёт, пока сервер пустит (до пары минут);
#   4. на сервере — первичная настройка: вход в GitHub по коду (код копируется, страница
#      открывается сама), набор morfeus, регистрация.
# Секретов в скрипте нет. Закрытый ключ остаётся только на этом компьютере.
param(
    [string]$Name = "",
    [string]$Login = "",
    [string]$ServerAddress = "134.122.61.217"
)

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

function Say([string]$Text) { Write-Host ""; Write-Host "== $Text" }
function Fail([string]$Text) { Write-Host ""; Write-Host "ОШИБКА: $Text" -ForegroundColor Red; throw "connect: $Text" }

if ($Name -notmatch '^[a-z][a-z0-9-]{0,19}$') { Fail "нужно имя устройства из сообщения администратора (латиница в нижнем регистре)." }
if ($Login -notmatch '^[A-Za-z0-9-]{1,39}$') { Fail "нужен логин GitHub из сообщения администратора." }
if (-not (Get-Command ssh -ErrorAction SilentlyContinue) -or -not (Get-Command ssh-keygen -ErrorAction SilentlyContinue)) {
    Fail "нет ssh. Параметры Windows -> Приложения -> Дополнительные компоненты -> добавить «Клиент OpenSSH», затем запустите команду ещё раз."
}

$SshDir = Join-Path $env:USERPROFILE ".ssh"
$Key = Join-Path $SshDir "id_ed25519_dev_vibe"
$Conf = Join-Path $SshDir "config"
$Start = "# >>> dev-vibe >>>"
$End = "# <<< dev-vibe <<<"
$Utf8NoBom = New-Object System.Text.UTF8Encoding $false

# 1. ключ и запись в .ssh\config
Say "1/4 Ключ для входа на сервер"
if (-not (Test-Path $SshDir)) { New-Item -ItemType Directory -Path $SshDir | Out-Null }
if (Test-Path $Key) {
    Write-Host "Ключ уже есть: $Key"
} else {
    Write-Host "Создаю ключ. Если спросит пароль для ключа (passphrase) — просто нажмите Enter два раза."
    & ssh-keygen -q -t ed25519 -f $Key -C "dev-vibe-$Name"
    if (-not (Test-Path "$Key.pub")) { Fail "ключ не создан." }
    Write-Host "Ключ создан: $Key (закрытая часть остаётся только на этом компьютере)"
}
$old = @()
if (Test-Path $Conf) { $old = [System.IO.File]::ReadAllLines($Conf) }
$kept = New-Object System.Collections.Generic.List[string]
$skip = $false
foreach ($l in $old) {
    if ($l -eq $Start) { $skip = $true; continue }
    if ($l -eq $End) { $skip = $false; continue }
    if (-not $skip) { $kept.Add($l) }
}
$keyPath = $Key -replace '\\', '/'
$block = @(
    $Start,
    "Host dev-vibe",
    "    HostName $ServerAddress",
    "    User dev-$Name",
    "    IdentityFile `"$keyPath`"",
    "    IdentitiesOnly yes",
    "    StrictHostKeyChecking accept-new",
    "    ServerAliveInterval 30",
    $End
)
$text = (($kept + $block) -join "`n") + "`n"
[System.IO.File]::WriteAllText($Conf, $text, $Utf8NoBom)
Write-Host "Сервер записан в $Conf как dev-vibe (пользователь dev-$Name)."
if ($env:MORFEUS_CONNECT_DRYRUN -eq "1") { Write-Host "DRYRUN: дальше не иду."; return }

# 2. ключ в аккаунте GitHub
Say "2/4 Ключ в GitHub ($Login)"
$pubLine = ([System.IO.File]::ReadAllText("$Key.pub")).Trim()
$parts = $pubLine -split '\s+'
$pub = "$($parts[0]) $($parts[1])"
function On-GitHub {
    try {
        $r = Invoke-WebRequest -UseBasicParsing -TimeoutSec 15 "https://github.com/$Login.keys"
        return ($r.Content -like "*$pub*")
    } catch { return $false }
}
if (On-GitHub) {
    Write-Host "Ключ уже добавлен в github.com/$Login."
} else {
    Set-Clipboard -Value $pubLine
    Write-Host "Сейчас откроется GitHub. Войдите в аккаунт $Login, если попросит, и:"
    Write-Host "  - Title: dev-vibe"
    Write-Host "  - Key: ключ уже скопирован — вставьте его (Ctrl+V)"
    Write-Host "  - нажмите Add SSH key (GitHub может спросить пароль или код — это нормально)."
    Start-Sleep -Seconds 2
    Start-Process "https://github.com/settings/ssh/new"
    Write-Host -NoNewline "Жду, пока ключ появится в GitHub"
    $found = $false
    for ($i = 0; $i -lt 180; $i++) {
        if (On-GitHub) { $found = $true; break }
        Write-Host -NoNewline "."
        Start-Sleep -Seconds 5
    }
    Write-Host ""
    if (-not $found) { Fail "за 15 минут ключ в github.com/$Login не появился. Добавьте его и запустите эту же команду ещё раз." }
    Write-Host "Ключ в GitHub есть."
}

# 3. сервер забирает ключи с GitHub раз в минуту. Пробуем редко: частые неудачные входы
#    сервер считает подбором и блокирует адрес на 30 минут.
Say "3/4 Жду, пока сервер пустит"
$ok = $false
for ($i = 1; $i -le 6; $i++) {
    & ssh -o BatchMode=yes -o ConnectTimeout=15 dev-vibe true 2>$null
    if ($LASTEXITCODE -eq 0) { $ok = $true; break }
    if ($i -eq 1) { Write-Host "Сервер ещё не подхватил ключ, проверяю раз в 30 секунд (до 3 минут)…" }
    Start-Sleep -Seconds 30
}
if (-not $ok) { Fail "сервер не пускает. Подождите 5 минут и запустите эту же команду ещё раз; если снова так — пришлите скриншот администратору." }
Write-Host "Сервер пускает."

# 4. первичная настройка на сервере. Код входа в GitHub копируем и открываем страницу сами.
Say "4/4 Настройка на сервере"
$script:opened = $false
& ssh -t dev-vibe dev-vibe-init | ForEach-Object {
    $line = "$_".TrimEnd("`r")
    Write-Host $line
    if (-not $script:opened -and $line -match 'code:\s*([A-Z0-9]{4}-[A-Z0-9]{4})') {
        $code = $Matches[1]
        Set-Clipboard -Value $code
        Write-Host ">>> Код $code скопирован. Открываю страницу GitHub: вставьте код и подтвердите (аккаунт $Login)."
        Start-Process "https://github.com/login/device"
        $script:opened = $true
    }
}
if ($LASTEXITCODE -ne 0) { Fail "настройка на сервере не закончилась (причина выше). Запустите эту же команду ещё раз — сделанное пропустится." }

Write-Host ""
Write-Host "Готово: ноутбук подключён к серверу разработки."
Write-Host ""
Write-Host "Осталось в приложении ChatGPT (режим Codex):"
Write-Host "  - Settings -> Coding -> Connections -> SSH -> Add -> отметить dev-vibe -> Add (статус Connected);"
Write-Host "  - Work -> Choose project -> New project -> папка на dev-vibe: /home/dev-$Name/morfeus-services"
Write-Host "    -> Use folder -> Create project -> Trust folder."
Write-Host "Дальше любая задача — новый чат в этом проекте."
