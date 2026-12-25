# Публикация CRL/AIA по HTTP, доверие через GPO и тестовый сертификат

> **Статус:** черновик, не проверялся на стенде. Проверяйте каждый шаг выводом
> команд и фиксируйте отклонения.

## Когда применять

- Issuing CA установлен и запущен.
- Нужно опубликовать CRL/AIA по HTTP, распространить доверие к корню через GPO,
  выпустить, проверить и отозвать тестовый сертификат.

## Предусловия

- [ ] `pki-01` работает, `certutil -CAInfo` показывает `EXAMPLE Issuing CA`.
- [ ] `pki.example.internal` резолвится в `192.0.2.20`, порт 80 доступен только
      из внутренних подсетей.
- [ ] Есть файлы `EXAMPLE-Root-CA.crt`, `EXAMPLE-Root-CA.crl` (с офлайн-носителя)
      и `EXAMPLE-Issuing-CA.cer`.
- [ ] На `pki-01` в `LocalMachine\Root` импортирован `EXAMPLE-Root-CA.crt`.
- [ ] Для лаборатории IIS ставится на `pki-01` (только статические CRL и
      сертификаты, **без Web Enrollment**); для эксплуатации — отдельный
      внутренний веб-сервер.

## Шаги

### 1. URL публикации на Issuing CA

```powershell
$ca = 'EXAMPLE Issuing CA'
$cfg = "HKLM:\SYSTEM\CurrentControlSet\Services\CertSvc\Configuration\$ca"

Set-ItemProperty -Path $cfg -Name CRLPublicationURLs -Value @(
  '1:C:\Windows\System32\CertSrv\CertEnroll\%3%8%9.crl',
  '2:http://pki.example.internal/crl/EXAMPLE-Issuing-CA%8.crl',
  '79:ldap:///CN=%7%8,CN=%2,CN=CDP,CN=Public Key Services,CN=Services,%6%10'
)
Set-ItemProperty -Path $cfg -Name CACertPublicationURLs -Value @(
  '1:C:\Windows\System32\CertSrv\CertEnroll\%1_%3%4.crt',
  '2:http://pki.example.internal/certs/EXAMPLE-Issuing-CA.crt',
  '79:ldap:///CN=%7,CN=AIA,CN=Public Key Services,CN=Services,%6%10'
)

certutil -setreg CA\CRLPeriodUnits 1
certutil -setreg CA\CRLPeriod Weeks
certutil -setreg CA\CRLDeltaPeriodUnits 1
certutil -setreg CA\CRLDeltaPeriod Days
Restart-Service certsvc
certutil -CRL
```

`%8` в URL Issuing CA даёт базовый CRL `EXAMPLE-Issuing-CA.crl` и delta
`EXAMPLE-Issuing-CA+.crl`. Для Root CA delta отключён, используется
`EXAMPLE-Root-CA.crl`.

### 2. IIS только для статических файлов

```powershell
Install-WindowsFeature Web-Server, Web-Static-Content, Web-Http-Logging -IncludeManagementTools
New-Item -ItemType Directory -Path C:\inetpub\wwwroot\certs, C:\inetpub\wwwroot\crl -Force | Out-Null
```

Разместить файлы (имена файлов — учебные):

| Файл в IIS | Откуда взять | Куда положить |
| --- | --- | --- |
| `EXAMPLE-Root-CA.crt` | офлайн-носитель Root CA | `C:\inetpub\wwwroot\certs\EXAMPLE-Root-CA.crt` |
| `EXAMPLE-Root-CA.crl` | офлайн-носитель Root CA | `C:\inetpub\wwwroot\crl\EXAMPLE-Root-CA.crl` |
| `EXAMPLE-Issuing-CA.crt` | `C:\Windows\System32\CertSrv\CertEnroll\EXAMPLE Issuing CA.crt` | `C:\inetpub\wwwroot\certs\EXAMPLE-Issuing-CA.crt` |
| `EXAMPLE-Issuing-CA.crl` | `...\CertEnroll\EXAMPLE Issuing CA.crl` | `C:\inetpub\wwwroot\crl\EXAMPLE-Issuing-CA.crl` |
| `EXAMPLE-Issuing-CA+.crl` | `...\CertEnroll\EXAMPLE Issuing CA+.crl` | `C:\inetpub\wwwroot\crl\EXAMPLE-Issuing-CA+.crl` |

Проверить чтение без аутентификации:

```powershell
Invoke-WebRequest http://pki.example.internal/certs/EXAMPLE-Root-CA.crt -UseBasicParsing | Select-Object StatusCode
Invoke-WebRequest http://pki.example.internal/crl/EXAMPLE-Issuing-CA.crl -UseBasicParsing | Select-Object StatusCode
```

> После каждого `certutil -CRL` (и после перевыпуска CRL Root CA) файлы в
> `C:\inetpub\wwwroot\crl` нужно заменить вручную или задачей планировщика.
> Иначе клиенты получат устаревший CRL. В IIS не включайте просмотр каталогов
> и не выставляйте наружу ничего, кроме этих статических файлов.

### 3. Доверие через GPO

1. Создайте/откройте GPO для компьютеров домена (имя, например,
   `GPO-RootCA-EXAMPLE`), привяжите к корню домена `example.internal`.
2. `Computer Configuration → Policies → Windows Settings → Security Settings →
   Public Key Policies → Trusted Root Certification Authorities` → Import →
   `EXAMPLE-Root-CA.crt`.
3. Убедитесь, что старый корень в GPO не добавляется.
4. На тестовом клиенте/сервере: `gpupdate /force`, затем:

```powershell
certutil -store Root | Select-String 'EXAMPLE Root CA'
```

5. На контроллерах домена проверьте применение политики и наличие корня в
   `LocalMachine\Root`.

### 4. Тестовый сертификат, отзыв и проверка

1. На тестовой ВМ (или через `certreq`) запросите сертификат по шаблону
   **Web Server** у `pki-01.example.internal\EXAMPLE Issuing CA`.
2. Проверьте цепочку и URL:

```powershell
certutil -verify -urlfetch C:\PKI\test-web.cer
certutil -dump C:\PKI\test-web.cer
```

В цепочке — `EXAMPLE Root CA` → `EXAMPLE Issuing CA` → тестовый сертификат;
AIA/CRL доступны по HTTP, ошибок загрузки нет.

3. Отзовите тестовый сертификат (причина — по смыслу теста, например
   `Superseded` или `Key Compromise`):

```powershell
certutil -revoke <serial> 1
certutil -CRL
```

Замените файлы CRL на веб-сервере (п. 2) и проверьте, что
`certutil -verify -urlfetch` показывает отозванный статус.

4. Проверьте журналы CA и события аудита; удалите тестовые сертификаты и
   запросы, если они больше не нужны.
5. Включайте минимально необходимые шаблоны (Domain Controller, Web Server,
   Computer, User, RDP) и автоэнроллмент только после успешного теста.

## Проверка

- [ ] `http://pki.example.internal/crl/EXAMPLE-Root-CA.crl` и
      `/crl/EXAMPLE-Issuing-CA.crl` отдают файлы (HTTP 200).
- [ ] `EXAMPLE-Issuing-CA.crt` и `EXAMPLE-Root-CA.crt` доступны по HTTP.
- [ ] Клиент доверяет `EXAMPLE Root CA` (GPO), цепочка тестового сертификата
      проходит `certutil -verify -urlfetch`.
- [ ] Отзыв тестового сертификата виден в CRL.
- [ ] CRL Issuing CA обновляется (1 неделя / delta 1 день), Root CRL — 12 месяцев.
- [ ] Старый корень не доверяется и не используется.
