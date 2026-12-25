# Офлайн Root CA (Standalone Root CA)

> **Статус:** черновик, не проверялся на стенде. Сверяйте вывод `certutil` с
> ожидаемым и фиксируйте отклонения.

## Когда применять

- Создание корня доверия нового двухуровневого PKI `example.internal`.
- Пересоздание лабораторного макета Root CA (с обязательной заменой всех
  сертификатов, выпущенных старым корнем).

## Предусловия

- [ ] Согласованы параметры: `EXAMPLE Root CA`, RSA 4096 / SHA-256, срок 20 лет,
      `CryptoProviderName` — программный KSP (для лаборатории) или HSM.
- [ ] ВМ `rootca-offline`: 2 vCPU, 4 ГБ RAM, 80–100 ГиБ qcow2, UEFI; **NIC не
      подключён** или сеть без uplink; автозапуск выключен.
- [ ] Windows Server 2025 Standard (Desktop Experience), workgroup, BitLocker на
      системном диске. Ключ восстановления BitLocker — в менеджере секретов.
- [ ] Локальный администратор с отдельным паролем (в менеджере секретов).
- [ ] Два зашифрованных офлайн-носителя и место в сейфе.
- [ ] Резервная копия конфигурации гипервизора и ВМ сделана до начала работ.

## Шаги

### 1. Подготовка ОС

1. Установить Windows Server 2025 Standard (Desktop Experience), имя компьютера
   `rootca-offline`, workgroup (в домен **не вводить**).
2. Не подключать сеть; не устанавливать лишние роли и агенты.
3. Включить BitLocker; ключ восстановления сохранить в менеджере секретов.
4. Создать каталог `C:\PKI`.

### 2. Установка роли и создание Root CA

В elevated PowerShell:

```powershell
Install-WindowsFeature ADCS-Cert-Authorization -IncludeManagementTools

Install-AdcsCertificationAuthority `
  -CAType StandaloneRootCA `
  -CACommonName 'EXAMPLE Root CA' `
  -KeyLength 4096 `
  -HashAlgorithmName SHA256 `
  -ValidityPeriod Years `
  -ValidityPeriodUnits 20 `
  -CryptoProviderName 'RSA#Microsoft Software Key Storage Provider' `
  -Force
```

Проверить: `certutil -CAInfo`, `Get-Service certsvc` (Running).

### 3. CDP/AIA и перевыпуск корневого сертификата

Задайте публичные URL сразу после установки роли, чтобы они попали в корневой
сертификат и CRL:

```powershell
$ca = 'EXAMPLE Root CA'
$cfg = "HKLM:\SYSTEM\CurrentControlSet\Services\CertSvc\Configuration\$ca"

Set-ItemProperty -Path $cfg -Name CRLPublicationURLs -Value @(
  '1:C:\Windows\System32\CertSrv\CertEnroll\%3%8%9.crl',
  '2:http://pki.example.internal/crl/EXAMPLE-Root-CA.crl'
)
Set-ItemProperty -Path $cfg -Name CACertPublicationURLs -Value @(
  '1:C:\Windows\System32\CertSrv\CertEnroll\%1_%3%4.crt',
  '2:http://pki.example.internal/certs/EXAMPLE-Root-CA.crt'
)

Restart-Service certsvc

# Перевыпуск корневого сертификата с тем же ключом, чтобы новые URL вошли
# в его расширения. До выпуска Issuing CA это безопасно.
certutil -renewCert ReuseOldKey
```

Проверить `certutil -dump` для нового сертификата: в CDP/AIA должны быть
`http://pki.example.internal/...`. Если `certutil -renewCert` недоступен —
перевыпустить через `certsrv.msc` → CA → All Tasks → Renew CA Certificate with
the same key.

Настройте срок корневого CRL (12 месяцев) и отключите delta CRL:

```powershell
certutil -setreg CA\CRLPeriodUnits 12
certutil -setreg CA\CRLPeriod Months
certutil -setreg CA\CRLDeltaPeriodUnits 0
Restart-Service certsvc
certutil -CRL
```

### 4. Шаблон для подчинённого CA

```powershell
certutil -SetCATemplates +"Subordinate Certification Authority"
```

Проверить в `certsrv.msc` → Certificate Templates. Другие шаблоны на Root CA не
включать.

### 5. Экспорт публичных файлов

```powershell
New-Item -ItemType Directory -Path C:\PKI -Force | Out-Null
certutil -ca.cert C:\PKI\EXAMPLE-Root-CA.crt
Copy-Item 'C:\Windows\System32\CertSrv\CertEnroll\EXAMPLE Root CA.crl' C:\PKI\EXAMPLE-Root-CA.crl -Force
certutil -dump C:\PKI\EXAMPLE-Root-CA.crt
certutil -dump C:\PKI\EXAMPLE-Root-CA.crl
```

Зафиксировать (не секреты): отпечатки SHA-1/SHA-256, серийный номер, срок
действия, наличие CDP/AIA. Файлы `.crt` и `.crl` позже переносятся на
веб-сервер `pki.example.internal` офлайн-носителем.

### 6. Резервная копия CA

```powershell
Stop-Service certsvc
certutil -backup C:\PKI\Backup
Start-Service certsvc
```

`certutil -backup` запросит пароль PFX — сохранить в менеджере секретов. В
`C:\PKI\Backup` должны быть сертификат CA, закрытый ключ, база и параметры
реестра. Проверить восстановление в отдельной изолированной ВМ до удаления
рабочей.

### 7. Офлайн-хранение

1. Штатно выключить `rootca-offline`; NIC отключён, автозапуск выключен.
2. На зашифрованный носитель сохранить: qcow2, XML домена, NVRAM (если есть),
   `C:\PKI\Backup`, `EXAMPLE-Root-CA.crt`, `EXAMPLE-Root-CA.crl`, SHA256SUMS,
   краткую инструкцию восстановления.
3. Сделать **две копии** на разных носителях; проверить восстановление одной из
   них в изолированной среде (CA запускается, ключ читается, CRL подписывается).
4. После проверки удалить ВМ `rootca-offline`, её диск, NVRAM и снапшоты с
   гипервизора. Носители подписать и убрать в сейф; пароли — в менеджере секретов.
5. При каждом извлечении Root CA для подписи Issuing CA или CRL работать в
   изолированной ВМ без сети и обновлять копии на обоих носителях.

## Проверка

- [ ] `certutil -CAInfo` показывает `EXAMPLE Root CA`, Standalone Root CA.
- [ ] Ключ RSA 4096, подпись SHA-256, срок 20 лет.
- [ ] В корневом сертификате есть CDP/AIA на `pki.example.internal`.
- [ ] `certutil -CRL` публикует CRL; срок CRL — 12 месяцев, delta отключён.
- [ ] Шаблон `Subordinate Certification Authority` доступен.
- [ ] `certutil -backup` создан, восстановление проверено.
- [ ] ВМ удалена с гипервизора; две копии — на офлайн-носителях.

## Если не сработало / откат

| Симптом | Что проверить |
| --- | --- |
| Роль не устанавливается | ВМ не в домене (для Standalone), имя CA не занято, служба `CertSvc` не настроена другой конфигурацией; журнал `C:\Windows\CertLog` |
| `certutil -renewCert` не обновил CDP/AIA | Перевыпустить сертификат через `certsrv.msc` (Renew CA Certificate with the same key), проверить `certutil -dump`; не выпускать Issuing CA, пока URL не попали в корневой сертификат |
| Ошибка `certutil -backup` | Не удалять ВМ и не считать PKI готовым; повторить backup, проверить место на диске и пароль PFX |
| Компрометация корневого ключа | Создать новый Root CA с новым ключом, перевыпустить Issuing CA и все сертификаты, старый корень удалить из доверенных |
