# postgres-table-cutover-demo

[![Check](https://github.com/sproshchaev/postgres-table-cutover-demo/actions/workflows/check.yml/badge.svg)](https://github.com/sproshchaev/postgres-table-cutover-demo/actions/workflows/check.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

**Сергей Прощаев**

[![Website](https://img.shields.io/badge/prosoft.pages.dev-blue?logo=googlechrome&logoColor=white)](https://prosoft.pages.dev)
[![LinkedIn](https://img.shields.io/badge/LinkedIn-sproshchaev-0A66C2)](https://www.linkedin.com/in/sproshchaev/)
[![Habr](https://img.shields.io/badge/Habr-sproshchaev-65A3BE?logo=habr&logoColor=white)](https://habr.com/ru/users/sproshchaev/)

---

## 1. Что это

Стенд к [статье на Хабре](https://habr.com/ru/companies/otus/articles/1114360/).
Два экземпляра PostgreSQL переносят одну таблицу через логическую репликацию,
затем право записи переходит на подписчик.

## Оглавление

- [Что внутри](#2-что-внутри)
- [Требования](#3-требования)
- [Быстрый старт](#4-быстрый-старт)
- [Использование](#5-использование)
- [Ограничения](#6-ограничения)
- [Лицензия](#7-лицензия)
- [Полезные ссылки](#8-полезные-ссылки)

## 2. Что внутри

- `compose.yaml` поднимает два экземпляра в отдельной сети без публикации портов.
- `schema.sql` создает таблицу, последовательность identity и роль приложения.
- `fence.sql` закрывает запись на источнике и фиксирует контрольную строку.
- `run.sh` проводит перенос и сверяет итог с `expected.txt`.

## 3. Требования

Bash, Docker Engine и Docker Compose v2. Образ обоих экземпляров PostgreSQL
закреплен на `postgres:19.0-bookworm`.

## 4. Быстрый старт

Из корня клона выполните одну команду.

```bash
./run.sh
```

Команда остановит свои контейнеры и удалит их тома при выходе.

## 5. Использование

Сначала стенд проверяет начальную копию и смену `effective_wal_level` без
перезапуска источника. Затем выключает подписку, чтобы изменения заведомо
отстали, и пытается записать строку через роль приложения на обоих экземплярах.
После применения контрольной строки стенд сравнивает таблицы целиком.

В публикацию входит только таблица. Скрипт выставляет последовательность на
приемнике после остановки записи на источнике и проверяет следующий ID.
Результаты семи проверок сверяются с `expected.txt`.

## 6. Ограничения

Стенд переносит одну таблицу с совместимой схемой. Для реального переключения
нужно найти все пути записи, включая фоновые задания и права через другие
роли. Штатный возврат на старый экземпляр возможен до первой новой записи
на приемнике. После этого потребуется перенести накопившиеся изменения.
Учетные данные в Compose предназначены для одноразовых контейнеров стенда.

## 7. Лицензия

[MIT](LICENSE).

## 8. Полезные ссылки

- [Статья на Хабре](https://habr.com/ru/companies/otus/articles/1114360/)
- [Логическая репликация в PostgreSQL 19](https://www.postgresql.org/docs/19/logical-replication.html)
- [Репликация последовательностей](https://www.postgresql.org/docs/19/logical-replication-sequences.html)
