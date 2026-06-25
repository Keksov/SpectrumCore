# Current Plan — Передача проекта (handover)

> Назначение: ввести нового исполнителя в курс дела по подпроекту **SpectrumCore CLI
> compute core** (аналог ffmpeg `showspectrumpic` без отрисовки UI). Здесь — текущее
> состояние, карта файлов и максимально подробный порядок дальнейших действий.

Дата составления: 2026-06-21
Рабочая папка (workspace root): `c:\projects\KKMindWave\SpectrumCore`
Ветка/коммит на момент передачи: `master` @ `1b50449` (запушено в `origin/master`).

---

## 0. TL;DR — где мы сейчас

- **Планирование завершено и закоммичено.** Реализация **не начиналась**: в леджере
  [showspectrum-cli-progress.json](showspectrum-cli-progress.json) все **20 шагов** в
  статусе `not-started`.
- Главный план: [showspectrum-cli-plan.md](showspectrum-cli-plan.md). Леджер прогресса
  (источник истины для возобновления): [showspectrum-cli-progress.json](showspectrum-cli-progress.json).
- Цель этого этапа — **только вычислительное CLI-ядро**. Любая отрисовка интерфейса
  (оси, легенда, поворот/ориентация, тайм-слайдер) — **не** в этом этапе, её делает UI позже.
- **Первое, что нужно сделать новому исполнителю:** выполнить шаг **S0.1**, затем **S0.2**
  (создать тестовую обвязку). См. §6 ниже — там пошагово.
- **Несохранённое изменение в рабочем дереве:** [cli/scripts/project_status_probe.py](../scripts/project_status_probe.py)
  — удалён неиспользуемый `import os` (1 строка, скорее всего автолинтер). Не относится к
  плану. Нужно либо закоммитить отдельным `chore`-коммитом, либо отменить (`git checkout --
  cli/scripts/project_status_probe.py`). Не смешивать с шагами плана.

---

## 1. Что это за проект и где границы

`SpectrumCore` — отдельный GPL-проект на Free Pascal (FPC), отдельный git-репозиторий
(не вложен в GnauralCore), один из корней мультирут-воркспейса.

**Конечная (отдалённая) цель:** полноценный режим просмотра спектрограммы на вкладке
«Аудио», как в Audacity (<https://manual.audacityteam.org/man/spectrogram_view.html>), с
тайм-слайдером, как в плеере расписаний.

**Цель ТЕКУЩЕГО этапа (этот план):** CLI-ядро, повторяющее *вычислительное* поведение
ffmpeg [`showspectrumpic`](https://ffmpeg.org/ffmpeg-filters.html#showspectrumpic), **за
вычетом отрисовки** интерфейса. На выходе — числовые данные (матрица/тайлы/запросы),
которые потом отрисует UI.

**В границах (compute):** STFT, оконные функции, шкалы интенсивности и частоты, режимы
данных (magnitude/phase/uphase), gain/drange/start/stop/saturation, combined/separate,
бинарная матрица + манифест, потоковая обработка длинных файлов, пирамида обзора для тайлов.

**Вне границ (UI/позже):** легенда, оси, подписи, поворот/ориентация, тайм-слайдер,
покраска (палитра→RGB допускается ТОЛЬКО как опциональная стадия для паритет-тестов).

---

## 2. Зафиксированные решения (Q&A с заказчиком, 2026-06-09)

Подробно — в [showspectrum-cli-plan.md](showspectrum-cli-plan.md) §2 и в
`decisions` внутри [showspectrum-cli-progress.json](showspectrum-cli-progress.json).
Кратко (они **обязательны**, не пересматривать без заказчика):

| # | Решение |
|---|---------|
| D1 | Каноничен **числовой результат**; палитра→RGB — опционально, только для паритет-тестов. UI рисует весь хром. |
| D2 | Должны проходить **оба** эталона — ffmpeg `showspectrumpic` **и** Audacity — с допусками по режимам. |
| D3 | **Объединить** one-shot CLI и долгоживущий JSON-воркер на **одном** вычислительном ядре. |
| D4 | Форматы вывода: **JSONL** + **бинарная матрица + JSON-манифест** + **опциональный PNG/BMP** (только тесты). |
| D5 | Параметры (compute): `scale` (lin/sqrt/cbrt/log/4thrt/5thrt), `fscale` (lin/log), полный `win_func` + `overlap`, `data` (magnitude/phase/uphase), `mode` (combined/separate), `gain`/`drange`/`start`/`stop`/`saturation`, палитра — опционально. Исключены `legend`/`orientation`/`rotation`. |
| D6 | Приёмка: **golden-регрессия — основной гейт** + **структурные допуски** против ffmpeg и Audacity. |
| D7 | Леджер: план-документ + JSON-чекпойнт в `cli/spec` (эта пара файлов). |
| D8 | Длинные файлы (потоковая обработка + пирамида обзора) — **в объёме** этого этапа. |

---

## 3. Карта файлов (что читать в первую очередь)

**План и прогресс (главное):**
- [showspectrum-cli-plan.md](showspectrum-cli-plan.md) — пошаговый план, протокол
  автономного исполнения, критерии приёмки, риски.
- [showspectrum-cli-progress.json](showspectrum-cli-progress.json) — **авторитетный**
  леджер: 20 шагов, зависимости (`dependsOn`), `verify`, поля `status/startedAt/
  finishedAt/blockedReason/evidence`, журнал `log[]`.

**Контракты/спеки:**
- [cli-contract.md](cli-contract.md) — текущий контракт one-shot CLI (`SpectrumCore.exe`).
- [fftw-worker-probe-contract.md](fftw-worker-probe-contract.md) — контракт JSON-воркера
  (10 команд). **Менять только аддитивно** (см. §7).
- [fftw-static-binding-design.md](fftw-static-binding-design.md) — дизайн статической
  линковки FFTW.
- `cli/spec/matrix-output-contract.md` — **будет создан** на шаге S3.1 (формат бинарной
  матрицы + манифеста).

**Исходный код-фундамент (на нём строим, НЕ переписываем):**
- [../core/SpectrumCoreAnalysisConfig.pas](../core/SpectrumCoreAnalysisConfig.pas) — запись
  конфигурации + парсинг/имена + проекции dB/нормализации/частоты. Уже есть: WindowSize,
  HopSize, Overlap, ChannelIdx, WindowFunc (hann/hamming/blackman), DataMode
  (magnitude/reassign/phase/uphase), FrequencyScale (lin/log), Start/StopFrequencyHz, Gain,
  FrequencyGain, DynamicRangeDb (drange), LimitDb (limit).
- [../core/SpectrumCoreStft.pas](../core/SpectrumCoreStft.pas) — STFT + окна Hann/Hamming/Blackman.
- [../core/SpectrumCoreFftwAnalysis.pas](../core/SpectrumCoreFftwAnalysis.pas) — FFTW-хранилище
  кадров/бинов; окна реассигнмента; развёртка фазы; `PointQuery`/`AreaQuery`.
- [../core/SpectrumCoreWavReader.pas](../core/SpectrumCoreWavReader.pas) — чтение WAV PCM 16/32 бит.
- [../core/SpectrumCoreViewportCache.pas](../core/SpectrumCoreViewportCache.pas) — кэш тайлов.
- [../SpectrumCore.pas](../SpectrumCore.pas) — one-shot CLI (argv: input/window/hop/channel/
  scale db|linear/db-floor/db-ceil/format jsonl). **Сейчас идёт по самостоятельному STFT-пути,
  не через FFTW-ядро** — цель объединения на шаге **S1.2**.
- [../SpectrumCoreFftwWorkerProbe.pas](../SpectrumCoreFftwWorkerProbe.pas) — JSON-воркер:
  ping, open-analysis, point-query, area-query, get-tile, aux-transform,
  mdct-edit-preview(-range), close-analysis, quit.
- `lib/src/` — статические бэкенды FFTW и AVTX, transform kernel, backend caps.

**Эталоны и фикстуры:**
- 7 канонических фикстур R5A: `sine440_1s_mono_44k`, `multitone_440_880_1760_2s`,
  `chirp_20_8000_3s`, `impulse_train_2s`, `silence_1s`, `melodic_contour_pitch_eac_4s`,
  `transient_burst_reassignment_2s`.
- `lib/audacity/master/research/ffmpeg/` — растровые эталоны ffmpeg (BMP + логи).
- `lib/audacity/master/research/audacity/` — захваты Audacity.
- `lib/audacity/master/research/comparison/` — пакеты сравнения SpectrumCore (manifest.json,
  session-transcript.jsonl, sha256), базовая линия паритета R5A.

**Документы статуса/решений (контекст, не править без нужды):**
- [r5a-final-parity-baseline-2026-06-04.md](../../lib/audacity/master/research/comparison/r5a-final-parity-baseline-2026-06-04.md)
  — базовая линия паритета (7 пакетов = «match»).
- [gate-consolidation-status-2026-06-08.md](../../lib/audacity/master/research/comparison/gate-consolidation-status-2026-06-08.md)
  — леджер гейтов (все scoped-CLOSED). Обновляется на S5.3.
- [backend-research-decision.md](../../lib/audacity/master/research/comparison/backend-research-decision.md)
  — архитектурное решение (FFTW primary, AVTX auxiliary).
- [executive-status-2026-06-09.md](../tmp/project_status_probe/executive-status-2026-06-09.md)
  — обзорный статус-отчёт (в `cli/tmp/`, не трекается).

---

## 4. Что уже реализовано (фундамент) и чего ещё нет

**Готово (использовать как есть):** общий вычислительный слой (config, STFT, FFTW-анализ,
WAV-чтение, кэш тайлов), JSON-воркер с 10 командами, базовый one-shot CLI, 7 фикстур,
растровые эталоны ffmpeg/Audacity, JSONL-транскрипты сравнения, леджеры гейтов/решений.

**Чего ещё нет (закрывает этот план):**
- Семейство `scale`: sqrt/cbrt/log/4thrt/5thrt (есть только db/linear).
- Полный набор оконных функций (есть только hann/hamming/blackman).
- `saturation`, многоканальный `mode` combined/separate.
- Проекция `fscale` lin/log в one-shot CLI; режимы `data` (phase/uphase) в one-shot CLI.
- Бинарная матрица + манифест; опциональная стадия палитра→RGB + растр.
- Потоковая обработка длинных файлов + пирамида обзора (под тайм-слайдер UI).
- **Автоматическая тестовая обвязка** (golden + structural + contract + unit) — её ещё нет.

---

## 5. Среда, инструменты и сборка

- **FPC 3.3.1:** `VendorsCore/fpc/fpc-main/bin/x86_64-win64/fpc.exe` (через
  [../fpc-x64.cfg](../fpc-x64.cfg)).
- **MinGW64 (для статической линковки):** корень `c:\bin\msys64\mingw64`.
- **Python 3.13:** `c:/python313/python.exe` (для скриптов анализа).
- **Сборка (запускать из `cli/`):**
  - one-shot CLI → [../build_x64.bat](../build_x64.bat) → `build/x64/SpectrumCore.exe`.
  - воркер → [../build_fftw_worker_probe_x64.bat](../build_fftw_worker_probe_x64.bat) →
    `build/x64/SpectrumCoreFftwWorkerProbe.exe` (линкует `libfftw3f.a` + `libavtx_bridge.a`).
  - viewport-cache probe → [../build_viewport_cache_probe_x64.bat](../build_viewport_cache_probe_x64.bat).
- **Терминал:** Windows PowerShell (pwsh). Команды по проекту оборачивать
  `Push-Location 'c:\projects\KKMindWave\SpectrumCore'; ...; Pop-Location`.
- **Соглашение по путям (из памяти проекта):** в готовых скриптах — **только относительные
  пути**; абсолютные допустимы лишь в отладочных скриптах при необходимости.

---

## 6. Как продолжать работу — подробный порядок действий

### 6.1 Протокол возобновления (выполнять в начале КАЖДОЙ сессии)

1. Открыть [showspectrum-cli-progress.json](showspectrum-cli-progress.json).
2. Найти первый шаг со `status != "done"` по порядку `steps[]`:
   - если шаг `in-progress`/`blocked` — продолжить **его** (сначала прогнать его
     `verify`, вдруг уже сделано);
   - иначе — первый `not-started`, у которого все `dependsOn` уже `done`.
3. Выполнить **Actions** шага (см. план §6), затем **Verification**.
4. Обновить леджер (§6.2) и напечатать статус (§6.3).

Шаги **идемпотентны**: повторный прогон не должен ломать состояние. Истина про «done» —
прохождение `verify`, а не память исполнителя.

### 6.2 Обновление леджера (после каждого перехода статуса)

В [showspectrum-cli-progress.json](showspectrum-cli-progress.json):
- старт: `status="in-progress"`, `startedAt` (UTC ISO-8601);
- успех: `status="done"`, `finishedAt`, заполнить `evidence[]` (пути к результатам тестов,
  коды выхода, пути golden-файлов, хэш коммита);
- провал/блок: `status="blocked"`, `blockedReason`; **не** переходить к зависимым шагам;
- добавить запись в `log[]`: `{ "ts", "step", "event", "note" }`;
- продублировать галочку в чек-листе плана (§6 в [showspectrum-cli-plan.md](showspectrum-cli-plan.md)).
- Обновить верхнеуровневые `updatedAt` (и `status` плана при завершении на S5.3).

### 6.3 Формат статус-отчёта (печатать после каждого шага)

```
[Sx.y] <название> — <done|in-progress|blocked>
  tests: <pass>/<total>  (<путь к выводу раннера>)
  next:  <id и название следующего шага>
```

### 6.4 Дисциплина гейтов

- Не помечать шаг `done`, пока `verify` не прошёл с нужными допусками.
- Не стартовать шаг, пока все его `dependsOn` не `done`.
- **Если изменение затрагивает JSON-контракт воркера — сначала прогнать `contract`-сьют**
  (регрессия против [fftw-worker-probe-contract.md](fftw-worker-probe-contract.md)), чтобы
  сохранить scoped-closure гейт.

### 6.5 Немедленные ближайшие шаги (конкретно)

**Шаг S0.1 — «Ledger & status protocol».**
- Действия: убедиться, что [showspectrum-cli-progress.json](showspectrum-cli-progress.json)
  валиден и протокол §6.1–6.3 соблюдается; сделать «сухой» прогон (прочитать леджер,
  напечатать вычисленный «следующий шаг»).
- Проверка (после создания раннера в S0.2): `run-parity-tests.ps1 -Suite ledger`
  возвращает 0 и печатает следующий актуальный шаг. До создания раннера допустимо
  проверить вручную (леджер парсится, DAG зависимостей без циклов — это уже подтверждено).

**Шаг S0.2 — «Acceptance harness skeleton» (это первая реальная задача со сборкой).**
Создать с нуля тестовую обвязку:
- `cli/scripts/run-parity-tests.ps1` — оркестратор. Флаги: `-Step <id>`,
  `-Suite ledger|unit|golden|structural|contract|all`, `-UpdateGolden` (только для
  генерации golden, никогда внутри гейта «done»). Делает идемпотентную сборку бинарей,
  запускает их на фикстурах из `parity-matrix.json`, сравнивает с golden из
  `cli/tests/golden/` в пределах допусков `parity-tolerances.json`, пишет результаты в
  `cli/tmp/parity/<timestamp>/` (JSON + человекочитаемое резюме), выходит ненулём при
  любом провале.
- `cli/spec/parity-tolerances.json` — допуски по режимам.
- `cli/spec/parity-matrix.json` — матрица «фикстура × параметры».
- `cli/tests/` — один тривиальный проходящий unit-тест на Паскале (по образцу
  `lib/tests/SpectrumCoreKernelTests.pas`).
- `cli/tests/golden/.gitkeep`.
- `contract`-сьют: проиграть минимум open-analysis → point-query → area-query → get-tile →
  close-analysis против **текущего** воркера и проверить ключи ответов из контракта.
- Проверка: `run-parity-tests.ps1 -Suite all` запускается, тривиальный unit зелёный,
  `contract` зелёный против **неизменённого** воркера (базовый снимок).

**Дальше по фазам** (полные Actions/Verification — в плане §6):
- **Phase 1 (S1.1–S1.3):** расширить конфиг (аддитивно: IntensityScale, Saturation,
  ChannelMode, полный win_func enum); перевести one-shot CLI на FFTW-ядро; единый источник
  проекции dB/нормализации/scale/saturation.
- **Phase 2 (S2.1–S2.6):** scale-семейство; полный набор окон; saturation/gain/drange/
  start/stop/limit; data-режимы в one-shot+binary; fscale lin/log в one-shot+tile;
  combined/separate.
- **Phase 3 (S3.1–S3.3):** бинарная матрица+манифест (+спека `matrix-output-contract.md`);
  эквивалентность JSONL↔binary; опциональная палитра→RGB + растр (только паритет).
- **Phase 4 (S4.1–S4.3):** потоковый STFT с бюджетом памяти; пирамида обзора + тайлы по
  (timeStart,timeEnd,zoom); бюджет памяти + вытеснение.
- **Phase 5 (S5.1–S5.3):** полная golden-матрица; структурные допуски vs ffmpeg+Audacity;
  обновить леджер гейтов, финальный статус, выставить `status=complete`.

---

## 7. Ключевые ограничения и риски

- **Эталон ffmpeg — только растр и ограничен.** Локальная сборка ffmpeg выдаёт **только
  BMP** и **отклоняет `overlap` у `showspectrumpic`**; паритет-тупл снимается через
  `showspectrum:slide=fullframe`. Сравнение — **структурное** (пики/наклоны/расстояния
  бинов), **не попиксельное**. Поэтому D6 делает golden-регрессию основным гейтом.
- **Стабильность контракта воркера.** Только аддитивные изменения; перед «done» на шаге,
  трогающем воркер, прогонять `contract`-сьют (сохранить scoped-closure гейт).
- **Защита от расползания объёма.** Шкалы только-Audacity (mel/bark/erb/period) **не** в D5;
  если понадобятся для UI — отдельный план. Хром (легенда/ориентация/поворот/оси) — в UI.
- **Детерминизм.** Golden воспроизводимы бит-в-бит при фиксированных FFTW/AVTX и тех же
  фикстурах; в манифест писать SHA-256.

---

## 8. Несохранённые изменения и гигиена git

- Рабочее дерево содержит одно изменение: [cli/scripts/project_status_probe.py](../scripts/project_status_probe.py)
  (удалён неиспользуемый `import os`). Это **не** часть плана. Рекомендация: закоммитить
  отдельным `chore`-коммитом либо откатить; не примешивать к коммитам шагов плана.
- План и леджер уже в `master` (`1b50449`, запушено). Деструктивные операции
  (`push --force`, `reset --hard`, удаление веток) — только с согласия заказчика.
- Коммиты шагов плана желательно атомарные, с указанием id шага (например
  `feat(cli): S2.1 intensity scale family`).

---

## 9. Контрольные точки приёмки (резюме)

`PASS = golden(diff ≤ tol) И structural(diff ≤ tol там, где есть эталон) И contract-зелёный
(если тронут воркер) И unit-зелёный (если тронут числовой код)`.

Допуски — в `cli/spec/parity-tolerances.json` (создаётся в S0.2), матрица — в
`cli/spec/parity-matrix.json`. Полное описание — в [showspectrum-cli-plan.md](showspectrum-cli-plan.md) §4.

---

## 10. Ссылки

- ffmpeg showspectrumpic — <https://ffmpeg.org/ffmpeg-filters.html#showspectrumpic>
- Audacity Spectrogram View — <https://manual.audacityteam.org/man/spectrogram_view.html>
- План — [showspectrum-cli-plan.md](showspectrum-cli-plan.md)
- Леджер прогресса — [showspectrum-cli-progress.json](showspectrum-cli-progress.json)
- Контракт воркера — [fftw-worker-probe-contract.md](fftw-worker-probe-contract.md)
- Контракт one-shot CLI — [cli-contract.md](cli-contract.md)
- Решение по бэкенду — [backend-research-decision.md](../../lib/audacity/master/research/comparison/backend-research-decision.md)
- Базовая линия паритета R5A — [r5a-final-parity-baseline-2026-06-04.md](../../lib/audacity/master/research/comparison/r5a-final-parity-baseline-2026-06-04.md)
- Леджер гейтов — [gate-consolidation-status-2026-06-08.md](../../lib/audacity/master/research/comparison/gate-consolidation-status-2026-06-08.md)
