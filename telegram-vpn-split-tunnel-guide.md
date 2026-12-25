# Telegram через VPN hidemy.name — split tunneling (только Telegram через VPN)

Настройка делает так, чтобы **hidemy.name VPN 3.0** всегда был подключён в фоне, но через VPN
шёл **только Telegram**, а весь остальной трафик шёл напрямую. Ручной полный VPN
(hidemy.name VPN 2.0) при этом остаётся отдельным ярлыком и не затрагивается.

Проверено на Windows 10/11, hidemy.name VPN 3.0 (версия 3.3.300.0).

---

## 1. Как это работает (кратко)

- Встроенный split tunneling в VPN 3.0 (3.3.300.0) **отключён разработчиком** — в логе
  `SplitTunnelAppProvider: disabled for diagnostics, skipping initialization`. Поэтому настройки
  `SplitTunnelIpAddressesJson` сами по себе маршруты не дают.
- Значит, split tunneling делается **на уровне OpenVPN**: в шаблоне
  `C:\Program Files\hidemy.name VPN 3.0\OpenVPN\template_config.ovpn` убирается
  `redirect-gateway def1` (он прокидывает через VPN весь интернет) и вместо него добавляются
  маршруты `route ... vpn_gateway` только для подсетей Telegram.
- Дополнительно правится `user.config` (Autoconnect, MinimizeOnConnect, CIDR-списки Telegram)
  и обходится баг с ведущим пробелом в имени сертификата (см. шаг 4).

Итоговая схема:

```
Telegram (149.154.160.0/20, 91.108.x.x, ...)  -->  VPN-туннель (TAP)  -->  сервер hidemy.name
Всё остальное (сайты, другие приложения)       -->  Ethernet напрямую (реальный IP)
```

---

## 2. Требования

- Windows 10/11, учётная запись с правами **администратора**.
- Установлен **hidemy.name VPN 3.0** (проверено на 3.3.300.0; путь установки по умолчанию
  `C:\Program Files\hidemy.name VPN 3.0\`).
- Аккаунт hidemy.name (вход в приложении), действующая подписка.
- Telegram установлен (путь приложения не важен — split tunneling идёт по IP-подсетям).

---

## 3. Подготовка (перед правками)

1. Установите и запустите VPN 3.0, войдите в аккаунт.
2. **Подключитесь один раз вручную** — приложение сгенерирует сертификаты и `user.config`.
3. **Полностью закройте VPN 3.0** (трей → Выход / завершить процесс). Все правки делаются
   при закрытом приложении, иначе оно перезапишет `user.config` при сохранении настроек.

---

## 4. Шаг 1. Найти и скопировать user.config

Файл настроек лежит здесь (путь с хэшем и версией):

```
%LOCALAPPDATA%\hidemy.name_VPN_3.0\hidemy.name_VPN_3.0_Path_<хэш>\<версия>\user.config
```

Найти его можно PowerShell-командой:

```powershell
Get-ChildItem "$env:LOCALAPPDATA\hidemy.name_VPN_3.0" -Recurse -Filter "user.config" |
  Select-Object FullName
```

Сделайте резервную копию:

```powershell
Copy-Item "<путь к user.config>" "<путь к user.config>.bak" -Force
```

---

## 5. Шаг 2. Правки user.config

Откройте `user.config` в редакторе (Блокнот / VS Code) и внесите:

1. **Autoconnect** — автоподключение при запуске:

```xml
<setting name="Autoconnect" serializeAs="String">
    <value>1</value>
</setting>
```

2. **MinimizeOnConnect** — сворачиваться в трей при подключении (если настройки нет — добавьте
   блок перед `</hidemy.name_VPN.Properties.Settings>`):

```xml
<setting name="MinimizeOnConnect" serializeAs="String">
    <value>True</value>
</setting>
```

3. **OpenVpnConfigFileNamesJson** — уберите ведущий пробел в ключе (это причина падения OpenVPN
   с ошибкой `Unrecognized option ... cert`):

```
было:  {" <CODE>":["in_ca.crt","in_<CODE>.crt","in_<CODE>.key"]}
стало: {"<CODE>":["in_ca.crt","in_<CODE>.crt","in_<CODE>.key"]}
```

где `<CODE>` — **ваш код** (число из ключа; оно же видно в именах файлов
`in_<КОД>.crt` в рабочем каталоге, см. раздел 7).

> ⚠️ Приложение может вернуть пробел обратно при сохранении настроек. Это не страшно —
> обходной путь описан в разделе 7 (он и так делается в любом случае).

4. **Списки подсетей Telegram** (для совместимости и на случай включения встроенного split
   tunneling в будущих версиях — добавьте, если настроек нет):

```xml
<setting name="SplitTunnelIpAddressesJson" serializeAs="String">
    <value>["91.108.4.0/22","91.108.8.0/22","91.108.12.0/22","91.108.16.0/22","91.108.20.0/22","91.108.56.0/22","91.105.192.0/23","149.154.160.0/20","185.76.151.0/24"]</value>
</setting>
<setting name="SplitTunnelIpIncludeMode" serializeAs="String">
    <value>True</value>
</setting>
<setting name="SplitTunnelAppPathsJson" serializeAs="String">
    <value>[]</value>
</setting>
```

---

## 6. Шаг 3. Правка шаблона OpenVPN (главное)

Файл: `C:\Program Files\hidemy.name VPN 3.0\OpenVPN\template_config.ovpn`
(нужны права администратора).

1. Сделайте копию:

```powershell
Copy-Item "C:\Program Files\hidemy.name VPN 3.0\OpenVPN\template_config.ovpn" `
          "C:\Program Files\hidemy.name VPN 3.0\OpenVPN\template_config.ovpn.bak" -Force
```

2. Найдите блок:

```
#remove to use your ISP's gateway
redirect-gateway def1
```

3. Замените его на (маршруты только для подсетей Telegram через VPN-шлюз):

```
#split tunneling: do not redirect the default gateway, route only Telegram CIDRs through VPN
pull-filter ignore "redirect-gateway"
route 91.108.4.0 255.255.252.0 vpn_gateway
route 91.108.8.0 255.255.252.0 vpn_gateway
route 91.108.12.0 255.255.252.0 vpn_gateway
route 91.108.16.0 255.255.252.0 vpn_gateway
route 91.108.20.0 255.255.252.0 vpn_gateway
route 91.108.56.0 255.255.252.0 vpn_gateway
route 91.105.192.0 255.255.254.0 vpn_gateway
route 149.154.160.0 255.255.240.0 vpn_gateway
route 185.76.151.0 255.255.255.0 vpn_gateway
```

4. Возьмите `ca`, `cert`, `key` в кавычки (обход бага с пробелом в имени сертификата):

```
ca "in_ca.crt"
cert "in_%CODE%.crt"
key "in_%CODE%.key"
```

---

## 7. Шаг 4. Обходной путь бага с пробелом в имени сертификата

В рабочем каталоге `C:\ProgramData\hidemy.name VPN 3.0\v3.3.300\` лежат сертификаты:
`in_ca.crt`, `in_<КОД>.crt`, `in_<КОД>.key`.

Если в `user.config` ключ с ведущим пробелом (`" <КОД>"`), приложение генерирует конфиг с
`cert "in_ <КОД>.crt"` и `key "in_ <КОД>.key"` (с пробелом). Чтобы OpenVPN не падал, создайте
копии сертификатов с пробелом в имени:

```powershell
$dir  = 'C:\ProgramData\hidemy.name VPN 3.0\v3.3.300'
$code = '<YOUR_CODE>'   # ваш код из user.config / из имён файлов in_<КОД>.crt

Copy-Item "$dir\in_$code.crt" "$dir\in_ $code.crt" -Force
Copy-Item "$dir\in_$code.key" "$dir\in_ $code.key" -Force
```

> Имена файлов с пробелом в PowerShell обязательно берите в кавычки.
> Если ключ в `user.config` без пробела — шаг не обязателен, но копии не помешают.

---

## 8. Шаг 5. Запуск и проверка

1. Запустите VPN 3.0 **от имени администратора** (правый клик по ярлыку →
   «Запуск от имени администратора»).
2. Дождитесь подключения (значок в трее → «Подключено»).
3. Проверки (PowerShell от администратора):

```powershell
# 1) нет маршрута по умолчанию через VPN (должно быть пусто / только Ethernet)
route print -4 | Select-String '0\.0\.0\.0|128\.0\.0\.0'

# 2) Telegram через VPN, остальное напрямую
Find-NetRoute -RemoteIPAddress 149.154.167.50   # должен показать TAP-интерфейс (VPN)
Find-NetRoute -RemoteIPAddress 8.8.8.8          # должен показать Ethernet

# 3) внешний IP должен быть реальным (не VPN)
Invoke-RestMethod 'https://api.ipify.org?format=json'
```

4. В логе `C:\ProgramData\hidemy.name VPN 3.0\v3.3.300\hidemy.name_VPN.log` после подключения
   должно быть `CONNECTED`. Строка `SplitTunnelAppProvider: disabled for diagnostics` —
   **это нормально** для версии 3.3.300.0 (встроенный split tunneling отключён, мы используем
   маршрутный).

Признак ошибки `Unrecognized option ... cert` в `OpenVPN.log` означает, что раздел 6 (кавычки)
или раздел 7 (копии сертификатов с пробелом) не сделаны.

---

## 9. Шаг 6. Автозапуск при входе в систему без UAC

Запустите PowerShell **от администратора** и выполните (подставьте свой логин):

```powershell
$action    = New-ScheduledTaskAction -Execute 'C:\Program Files\hidemy.name VPN 3.0\hidemy.name VPN 3.0.exe' -WorkingDirectory 'C:\Program Files\hidemy.name VPN 3.0'
$trigger   = New-ScheduledTaskTrigger -AtLogOn -User '<YOUR_LOGIN>'   # ваш логин
$principal = New-ScheduledTaskPrincipal -UserId '<YOUR_LOGIN>' -LogonType Interactive -RunLevel Highest
$settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Hours 0)

Register-ScheduledTask -TaskName 'hidemy.name VPN 3.0 AutoStart' -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force
```

Проверка:

```powershell
Get-ScheduledTask -TaskName 'hidemy.name VPN 3.0 AutoStart'   # State: Ready
```

Перезагрузитесь и убедитесь, что VPN поднялся сам, без запроса UAC.

---

## 10. Как выключить настройку (вернуть полный VPN 3.0)

Чтобы VPN 3.0 снова перекрывал весь интернет:

1. Полностью закройте VPN 3.0.
2. Удалите задачу автозапуска:

```powershell
Unregister-ScheduledTask -TaskName 'hidemy.name VPN 3.0 AutoStart' -Confirm:$false
```

3. Восстановите шаблон OpenVPN из копии:

```powershell
Copy-Item "C:\Program Files\hidemy.name VPN 3.0\OpenVPN\template_config.ovpn.bak" `
          "C:\Program Files\hidemy.name VPN 3.0\OpenVPN\template_config.ovpn" -Force
```

(или вручную: верните `redirect-gateway def1` вместо блока split tunneling; кавычки у
`ca`/`cert`/`key` можно оставить — они не мешают).

4. (Необязательно) восстановите `user.config` из копии:

```powershell
Copy-Item "<путь к user.config>.bak" "<путь к user.config>" -Force
```

5. Запустите VPN 3.0 — он снова перекроет весь интернет (внешний IP станет VPN).

---

## 11. Ручной полный VPN (hidemy.name VPN 2.0)

- VPN 2.0 настройкой **не затронут** — ярлык на рабочем столе, работает как полный VPN.
- ⚠️ **Не запускайте VPN 2.0 и VPN 3.0 одновременно** — будет конфликт маршрутов.
- Порядок переключения:
  1. Для полного VPN: выйдите из VPN 3.0 (трей → Выход / завершить процесс).
  2. Запустите hidemy.name VPN 2.0 ярлыком и включите его вручную.

---

## 12. Частые проблемы

| Симптом | Причина | Решение |
|---|---|---|
| `Unrecognized option ... cert` в `OpenVPN.log` | ведущий пробел в `OpenVpnConfigFileNamesJson` | кавычки в шаблоне (раздел 6) + копии сертификатов с пробелом (раздел 7) |
| Весь трафик идёт через VPN | не убран `redirect-gateway def1` | повторите раздел 6 |
| Telegram не через VPN | нет маршрутов Telegram / не запущен от администратора | разделы 6–7, запуск от администратора |
| Ошибка `0x800702E4` при переименовании TAP-адаптера | нет прав на переименование | не критично, на работу не влияет |
| `SplitTunnelAppProvider: disabled for diagnostics` в логе | встроенный split tunneling отключён в 3.3.300.0 | это нормально, используется маршрутный split tunneling |

---

## 13. Приложение: скрипт автоматической настройки

В папке `docs` лежит скрипт `telegram-vpn-split-tunnel-setup.ps1`, который выполняет разделы
4–9 автоматически (нужны права администратора). Запуск:

```powershell
powershell -ExecutionPolicy Bypass -File .\telegram-vpn-split-tunnel-setup.ps1
```

Скрипт сам найдёт `user.config`, исправит настройки, пропатчит шаблон OpenVPN, создаст копии
сертификатов с пробелом, зарегистрирует задачу автозапуска и выведет проверку маршрутов.

Откат настройки (вернуть полный VPN 3.0):

```powershell
powershell -ExecutionPolicy Bypass -File .\telegram-vpn-split-tunnel-setup.ps1 -Uninstall
```
