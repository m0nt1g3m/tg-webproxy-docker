# Telegram WEB proxy за EdgeProxy

Docker-сборка для официального [`telegramdesktop/tproxy-server`](https://github.com/telegramdesktop/tproxy-server) и официального MTProxy. Это не готовый публичный сайт и не самостоятельный HTTPS-прокси: нужен собственный сайт, домен, секрет и уже работающий EdgeProxy.

## Схема

```text
Интернет :80/:443
      |
   EdgeProxy (TLS, публичный домен)
      | HTTP -> 127.0.0.1:18080 на Docker-хосте
   socat bridge :18080 -> 127.0.0.1:8080
      | relay и MTProxy работают в общей network namespace
   tproxy-server :8080 -> 127.0.0.1:2398 -> официальный MTProxy
```

Relay upstream принимает только числовые loopback-адреса для своих listeners и MTProxy backend. Поэтому контейнеры `relay` и `mtproxy` делят одну network namespace, а relay обращается к backend строго по `127.0.0.1:2398`. Отдельный `edgeproxy-bridge` пробрасывает loopback relay на порт контейнера; Compose публикует его на хосте только как `127.0.0.1:18080`. Порты хоста 80/443 этот проект не занимает, порт MTProxy 2398 наружу не публикуется.

Оба upstream-архива в Dockerfile закреплены конкретными revision и SHA-256. Docker-сборка рассчитана на `linux/amd64`, как официальный upstream MTProxy.

## Перед запуском

1. Создайте DNS `A`-запись домена, например `proxy.example.com`, на публичный IPv4 сервера. Не добавляйте `AAAA`, если IPv6 до сервера реально не работает.
2. Подготовьте свой сайт с `site/index.html`. Не используйте одинаковую стандартную страницу на публичных прокси.
3. Создайте каталоги данных и скопируйте примеры:

   ```sh
   mkdir -p secrets site state
   cp .env.example .env
   cp config.example.json config.json
   cp profiles.example.json secrets/profiles.json
   ```

4. Создайте клиентский секрет:

   ```sh
   openssl rand -hex 16
   ```

   Вставьте один и тот же результат в `MTPROXY_SECRET` файла `.env` и в поле `secret` файла `secrets/profiles.json`. Укажите реальный публичный IPv4, с которого исходящие соединения Docker-хоста видны в интернете, в `MTPROXY_PUBLIC_IP` (можно проверить на хосте командой `curl -4 https://api.ipify.org`). Оставленное пустым значение намеренно блокирует запуск до настройки. Замените `public_hostname` в `config.json` на lowercase ASCII/IDNA домен. Не публикуйте `.env`, `secrets/` или содержимое `state/`.
5. Загрузите официальные конфигурационные файлы MTProxy:

   ```sh
   curl --fail --location https://core.telegram.org/getProxySecret \
     --output secrets/proxy-secret
   curl --fail --location https://core.telegram.org/getProxyConfig \
     --output secrets/proxy-multi.conf
   ```

6. Проверьте владельцев и права (для обычного Linux Docker-хоста; UID `10001` — relay, `10002` — MTProxy):

   ```sh
   sudo chown 10001:10001 secrets/profiles.json
   sudo chmod 0400 secrets/profiles.json
   sudo chown 10002:10002 secrets/proxy-secret secrets/proxy-multi.conf
   sudo chmod 0400 secrets/proxy-secret secrets/proxy-multi.conf
   sudo chown 10001:10001 state
   umask 077
   openssl rand -out state/token.key 32
   sudo chown 10001:10001 state/token.key
   chmod 0400 state/token.key
   ```

   Token key создаётся один раз и хранится в `state/`; сохраните его вместе с резервной копией. Не удаляйте volume/directory и не генерируйте ключ заново при обычном обновлении — смена ключа инвалидирует активные relay tokens.

7. Поместите реальный сайт в `site/`. Relay требует `site/index.html` и использует содержимое этого каталога только для чтения.

## Сборка и запуск

```sh
docker compose config -q
docker compose build
docker compose up -d
docker compose ps
```

Сборка загружает закреплённые версии upstream-кода. На ARM-машине потребуется поддержка эмуляции `linux/amd64`; production-хост должен соответствовать поддерживаемой upstream архитектуре x86_64.

Проверка с Docker-хоста:

```sh
curl --fail --show-error http://127.0.0.1:18080/
```

Порт 8081 (relay admin/health) и порты 2398/8888 MTProxy не публикуются на хост. Снаружи должны быть доступны только 80/443 через EdgeProxy.

## Настройка EdgeProxy

- DNS домена должен указывать на сервер EdgeProxy. EdgeProxy остаётся единственным владельцем публичных портов 80/443 и завершает TLS для `proxy.example.com`.
- Добавьте hostname `proxy.example.com` в EdgeProxy и направьте **все пути и методы** этого hostname на HTTP upstream `127.0.0.1:18080` на Docker-хосте. Это адрес хоста, не Docker service DNS. Если EdgeProxy работает в контейнере, используйте его настроенный host-loopback relay, который даёт доступ к host `127.0.0.1:18080`.
- Передавайте исходный `Host` и ровно один корректный IP в `X-Forwarded-For`. Не добавляйте несколько адресов в этот заголовок. Relay должен оставаться единственным backend для всего hostname; не отдавайте отдельные статические пути напрямую в обход relay.
- Не включайте access logging сырого URI, query string, authorization headers или тел запросов на relay-маршруте. Не настраивайте EdgeProxy на upstream-порт 2398 или admin-порт 8081.
- Сохраните обычную HTTPS-обработку домена в EdgeProxy. Этот проект не поднимает Caddy и не меняет EdgeProxy-конфигурацию.

## Проверки и важные ограничения

MTProxy в Docker обычно находится за NAT. `run-mtproxy` определяет контейнерный IPv4 и передаёт `--nat-info <container-ip>:<MTPROXY_PUBLIC_IP>`. В закреплённом MTProxy `--nat-info` переводит именно локальный IPv4 в адрес, который Telegram middle-end увидит снаружи; он не определяет этот адрес автоматически. Для assertion `client_ip` должен быть ненулевым после перевода. Если `MTPROXY_PUBLIC_IP=0.0.0.0`, правило переводит `172.18.0.2` в ноль и вызывает падение при настройке RPC-шифрования. Теперь entrypoint отвергает непубличный IPv4 до запуска MTProxy и печатает строку `MTProxy NAT mapping: <container-ip> -> <public-ip>`. Для существующей установки проверьте только `MTPROXY_PUBLIC_IP` в `.env` и исправьте на фактический публичный IPv4 исходящего трафика; секреты менять не нужно. Пересоберите образ с обновлённым entrypoint и пересоздайте сервисы: `docker compose build && docker compose up -d --force-recreate`. Не указывайте адрес контейнера `172.18.0.2`, `0.0.0.0`, адрес из `.env.example` либо доменное имя.

После запуска проверьте с внешней сети сайт, сертификат и доступность WEB proxy в совместимом Telegram-клиенте. Внешние подключения к 2398, 8080 и 8081 должны быть закрыты. Секрет задаётся в клиенте как 32 lowercase hex-символа; hostname — `proxy.example.com` (без `https://` и порта).

Проект не запускает upstream `deploy/install.sh`: тот устанавливает systemd/Caddy и заменяет активный Caddyfile, что несовместимо с действующим EdgeProxy.
