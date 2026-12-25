# Issuing CA: создание, запрос и подпись на Root CA

> **Статус:** черновик, не проверялся на стенде. Параметры `Install-AdcsCertificationAuthority`
> и `certreq` сверяйте с вашей версией Windows Server 2025.

## Когда применять

- Root CA создан, его резервная копия проверена и восстановление работает.
- Нужно развернуть `EXAMPLE Issuing CA` в домене `example.internal` и подписать
  его сертификат на офлайн Root CA.

## Предусловия

- [ ] `pki-01.example.internal` (`192.0.2.20`) — отдельная ВМ, не контроллер
      домена; статический IP, шлюз `192.0.2.1`, DNS `192.0.2.53`.
- [ ] DNS: A-записи `pki-01` и `pki` → `192.0.2.20`, PTR
      `20.2.0.192.in-addr.arpa` → `pki-01.example.internal`.
- [ ] ВМ введена в домен `example.internal` и перемещена в OU серверов.
- [ ] В `LocalMachine\Root` на `pki-01` импортирован **только** новый
      `EXAMPLE-Root-CA.crt` (старого корня быть не должно).
- [ ] Root CA доступен в изолированной среде; есть офлайн-носители для переноса
      CSR и сертификата.
- [ ] Пароли и пароль PFX Root CA — в менеджере секретов.

## Шаги

### 1. Установка роли на `pki-01`

```powershell
Install-WindowsFeature ADCS-Cert-Authorization -IncludeManagementTools
```

Базовые меры: firewall, аудит, PowerShell logging, ограничение RDP, отдельные
PKI-администраторы.

### 2. Создание запроса (CSR)

```powershell
New-Item -ItemType Directory -Path C:\PKI -Force | Out-Null

Install-AdcsCertificationAuthority `
  -CAType EnterpriseSubordinateCA `
  -CACommonName 'EXAMPLE Issuing CA' `
  -KeyLength 4096 `
  -HashAlgorithmName SHA256 `
  -ValidityPeriod Years `
  -ValidityPeriodUnits 10 `
  -CryptoProviderName 'RSA#Microsoft Software Key Storage Provider' `
  -OutputCertRequestFile C:\PKI\EXAMPLE-Issuing-CA.req `
  -Force

certutil -hashfile C:\PKI\EXAMPLE-Issuing-CA.req SHA256
```

Закрытый ключ Issuing CA остаётся на `pki-01` (или в HSM) и на Root CA не
передаётся. Записать SHA-256 CSR. Скопировать `.req` на одноразовый носитель
(ISO/виртуальный диск); сеть и общие папки не использовать.

### 3. Подпись на Root CA (офлайн)

1. Включить Root CA в изолированной среде без сети, перенести
   `EXAMPLE-Issuing-CA.req` через носитель, сверить SHA-256.
2. Убедиться, что служба CA запущена (`certutil -CAInfo`), шаблон
   `Subordinate Certification Authority` доступен.
3. Выпустить сертификат подчинённого CA:

```powershell
certreq -submit -config "ROOTCA-OFFLINE\EXAMPLE Root CA" `
  -attrib "CertificateTemplate:Subordinate Certification Authority" `
  C:\PKI\EXAMPLE-Issuing-CA.req C:\PKI\EXAMPLE-Issuing-CA.cer
```

Если `certreq` не принимает шаблон по имени — выпустить через `certsrv.msc` →
Request a certificate → advanced → submit request, выбрав шаблон
`Subordinate Certification Authority`.

4. Проверить сертификат:

```powershell
certutil -dump C:\PKI\EXAMPLE-Issuing-CA.cer
```

Ожидаемо: Subject `CN=EXAMPLE Issuing CA`, Issuer `CN=EXAMPLE Root CA`, ключ
RSA 4096, срок не больше 10 лет, Basic Constraints `CA=True`, CDP/AIA указывают
на `pki.example.internal`.

5. Записать `.cer` на отдельный носитель, выключить Root CA, временные файлы на
   Root CA удалить. Вернуть Root CA и обновлённые копии в сейф.

### 4. Установка сертификата на `pki-01`

1. Перенести `EXAMPLE-Issuing-CA.cer` через носитель; сверить SHA-256.
2. Установить сертификат и запустить службу:

```powershell
certreq -accept C:\PKI\EXAMPLE-Issuing-CA.cer
Start-Service certsvc
certutil -CAInfo
```

3. Проверить цепочку:

```powershell
$ca = Get-ChildItem Cert:\LocalMachine\My | Where-Object { $_.Subject -eq 'CN=EXAMPLE Issuing CA' }
$ca | Select-Object Subject, Issuer, Thumbprint, NotBefore, NotAfter
certutil -verify -urlfetch $ca.Thumbprint
```

На этом этапе HTTP-публикация может быть ещё не настроена — ошибки загрузки
AIA/CRL по HTTP ожидаемы. После настройки публикации (`docs/04-publish-crl-aia.md`)
команда должна проходить без ошибок цепочки.

4. Удалить временные CSR/сертификат с `pki-01` после проверки; зафиксировать
   отпечатки Issuing CA в документации. При необходимости импортировать
   `EXAMPLE-Root-CA.crt` в `LocalMachine\Root` и позже распространить через GPO.

## Проверка

- [ ] `pki-01` — член домена, не DC; IP, DNS и PTR корректны.
- [ ] Сертификат Issuing CA подписан `EXAMPLE Root CA`, `CA=True`, RSA 4096,
      срок не больше 10 лет.
- [ ] Приватный ключ Issuing CA не покидал `pki-01`/HSM.
- [ ] `certutil -CAInfo` показывает `EXAMPLE Issuing CA`; `CertSvc` запущена.
- [ ] Root CA выключен, его обновлённые копии — на офлайн-носителях.

## Если не сработало / откат

| Симптом | Что проверить |
| --- | --- |
| `Install-AdcsCertificationAuthority` не создаёт CSR | Членство в домене, права Enterprise Admin/локального администратора, DNS-имя, нет ранее установленного CA; журнал `C:\Windows\CertLog` |
| Root CA не принимает CSR | Запрос не повреждён, совпадает шаблон, CA запущена, шаблон разрешён |
| `certreq -accept` не запускает службу | Issuing CA установлен как subordinate, CSR соответствует тому же ключу; журналы `CertSvc` и `C:\Windows\CertLog` |
| Ошибка цепочки | На `pki-01` и клиентах доверен именно `EXAMPLE Root CA`, а не старый корень |
| Нужно откатиться | Удалить неудачную установку CA (не оставлять полунастроенный CA в сети), при необходимости пересоздать `pki-01`; Root CA без необходимости не пересоздавать |
