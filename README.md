# ad-pki-lab

Двухуровневый PKI на базе Active Directory Certificate Services (AD CS):
**офлайн Root CA** (Standalone, вне домена, без сети) → **Issuing CA**
(Enterprise Subordinate в домене) → публикация CRL/AIA по HTTP → доверие через
GPO → выпуск, проверка и отзыв тестового сертификата.

> **Статус: инструкция-черновик.** Команды составлены по документации Microsoft
> и не проверялись на боевом стенде. Перед применением обязательно прогоните весь
> цикл в изолированной лаборатории и зафиксируйте отклонения. Это учебный
> runbook, а не аттестованное решение.

## Зачем это нужно

Корпоративный PKI нужен, когда сертификаты должны выдаваться внутри организации:
веб-серверы и балансировщики, RDP, VPN, Wi-Fi 802.1X, машинный и пользовательский
сертификаты, подпись кода и документов. Двухуровневая схема с офлайн-корнем —
базовая практика: корневой ключ появляется в сети только для подписи Issuing CA
и CRL.

```mermaid
flowchart TB
  subgraph OFFLINE["Офлайн-контур (сеть не подключена)"]
    ROOT["EXAMPLE Root CA<br/>Standalone Root CA<br/>RSA 4096 / SHA-256 / 20 лет"]
  end
  subgraph PROD["Сеть организации"]
    ISSUING["EXAMPLE Issuing CA<br/>Enterprise Subordinate<br/>RSA 4096 / SHA-256 / 10 лет"]
    HTTP["pki.example.internal<br/>статические CRL и сертификаты (HTTP)"]
    GPO["GPO: доверие к корню"]
    CLIENT["Клиенты, серверы, службы"]
  end
  ROOT -- "подписывает сертификат Issuing CA" --> ISSUING
  ROOT -- "публикует Root CRL" --> HTTP
  ISSUING -- "публикует CRL и сертификат" --> HTTP
  GPO --> CLIENT
  HTTP --> CLIENT
  ISSUING -- "выдаёт сертификаты" --> CLIENT
```

## Состав

| Файл | О чём |
| --- | --- |
| `docs/01-architecture.md` | Архитектура, имена, адресация, машины, правила, резервные копии |
| `docs/02-offline-root-ca.md` | Создание офлайн Root CA, CDP/AIA, перевыпуск сертификата, backup и офлайн-хранение |
| `docs/03-issuing-ca.md` | Создание Issuing CA, CSR, подпись на Root CA, установка сертификата |
| `docs/04-publish-crl-aia.md` | Публикация CRL/AIA по HTTP (IIS), доверие через GPO, выпуск/отзыв тестового сертификата |
| `docs/05-checklist-and-rollback.md` | Приёмка, типовые ошибки и откат |
| `scripts/Test-PkiHealth.ps1` | Read-only проверка: служба CA, корень в хранилище, доступность CRL/AIA по HTTP |

## Учебные значения

Все имена и адреса — вымышленные; замените их на свои:

| Параметр | Значение в примере |
| --- | --- |
| Домен / NetBIOS | `example.internal` / `EXAMPLE` |
| Root CA | `EXAMPLE Root CA`, ВМ `rootca-offline`, workgroup, без NIC |
| Issuing CA | `EXAMPLE Issuing CA`, ВМ `pki-01.example.internal` = `192.0.2.20` |
| Веб-публикация | `http://pki.example.internal` (`192.0.2.20`, IIS только для статики) |
| Файлы | `EXAMPLE-Root-CA.crt/.crl`, `EXAMPLE-Issuing-CA.crt/.crl`, delta `EXAMPLE-Issuing-CA+.crl` |
| ОС | Windows Server 2025 (Desktop Experience); для лаборатории допустима Evaluation |

## Порядок прохождения

1. Подготовить изолированную лабораторию и две ВМ (`docs/01-architecture.md`).
2. Создать офлайн Root CA, настроить CDP/AIA и CRL, сделать и проверить backup,
   погасить ВМ (**`docs/02-offline-root-ca.md`**).
3. Создать Issuing CA, выпустить CSR, подписать его на Root CA, установить
   сертификат и запустить службу (**`docs/03-issuing-ca.md`**).
4. Опубликовать CRL/AIA по HTTP, распространить корень через GPO, выпустить и
   отозвать тестовый сертификат (**`docs/04-publish-crl-aia.md`**).
5. Пройти чек-лист приёмки и уметь откатиться (**`docs/05-checklist-and-rollback.md`**).

## Проверка здоровья

На машине Issuing CA (PowerShell от администратора):

```powershell
.\scripts\Test-PkiHealth.ps1
# или с явными параметрами:
.\scripts\Test-PkiHealth.ps1 -IssuingCaConfig 'pki-01\EXAMPLE Issuing CA' `
  -PkiBaseUrl 'http://pki.example.internal'
```

Скрипт ничего не меняет: вызывает `certutil -CAInfo`, проверяет статус службы
`CertSvc`, наличие корня в `LocalMachine\Root` и HTTP-доступность файлов CRL и
сертификатов. В CI проверяется только синтаксис PowerShell-скрипта.

## Правила безопасности

- Ключ Root CA не покидает офлайн-ВМ; копии — на двух зашифрованных носителях
  в сейфе, пароли — в менеджере секретов.
- Root CA не вводится в домен, NIC отключён, после использования ВМ выключается
  и удаляется с гипервизора (копии остаются на носителях).
- Issuing CA — отдельная ВМ, не контроллер домена; приватный ключ не покидает её.
- Пароли, PFX и ключи восстановления не попадают в заметки, README и git.
- В боевой сети нет Web Enrollment на этой ВМ: IIS отдаёт только статические CRL
  и сертификаты.

## Лицензия

[MIT](LICENSE) © 2026 SlvBz
