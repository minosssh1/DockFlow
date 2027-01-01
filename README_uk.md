<div align="center">

# 🌊 DockFlow for macOS

**Плавне керування Доком, розумне закриття вікон (`⌘Q`) та живий інтерфейс у стилі матового скла.**

<br/>

<p align="center">
  <img src="https://img.shields.io/github/v/release/minosssh1/DockFlow?style=for-the-badge&label=Release&color=ECECEC&labelColor=1F1522" alt="Latest Release" />
  <img src="https://img.shields.io/badge/macOS-14.0%2B-ECECEC?style=for-the-badge&logo=apple&logoColor=white&labelColor=1F1522" alt="macOS 14.0+" />
  <img src="https://img.shields.io/badge/Universal-arm64_%2B_x86__64-ECECEC?style=for-the-badge&labelColor=1F1522" alt="Universal macOS (Apple Silicon & Intel)" />
  <img src="https://img.shields.io/badge/CPU_Idle-0.0%25-4ADE80?style=for-the-badge&labelColor=1F1522" alt="0.0% Idle CPU" />
  <img src="https://img.shields.io/badge/Swift-Native-F05138?style=for-the-badge&logo=swift&logoColor=white&labelColor=1F1522" alt="Swift" />
  <img src="https://img.shields.io/badge/License-MIT-ECECEC?style=for-the-badge&labelColor=1F1522" alt="MIT License" />
  <img src="https://img.shields.io/github/downloads/minosssh1/DockFlow/total?style=for-the-badge&label=%D0%97%D0%B0%D0%B2%D0%B0%D0%BD%D1%82%D0%B0%D0%B6%D0%B5%D0%BD%D0%BD%D1%8F&color=ECECEC&labelColor=1F1522" alt="Завантаження" />
  <img src="https://hits.sh/github.com/minosssh1/DockFlow.svg?style=for-the-badge&label=%D0%9F%D0%B5%D1%80%D0%B5%D0%B3%D0%BB%D1%8F%D0%B4%D0%B8&color=ECECEC&labelColor=1F1522" alt="Перегляди" />
</p>

<p align="center">
  <a href="README.md"><b>🇷🇺 Русский</b></a> &nbsp;&nbsp;·&nbsp;&nbsp; <a href="README_en.md"><b>🇺🇸 English</b></a> &nbsp;&nbsp;·&nbsp;&nbsp; <b>🇺🇦 Українська</b>
</p>

<br/>

<img src="assets/screenshots/showcase_mono_uk.png" width="880" alt="DockFlow — Правила, Винятки та Система" />

</div>

<br/>

> 🔱 **Про проєкт та авторство:**  
> **DockFlow** — глибоко перероблений форк **[DockMinimizer](https://github.com/JackTonyMa/DockMinimizer)** від *JackTonyMa*.  
> Створений і розвивається **[@minosssh1](https://github.com/minosssh1)** спільно з **Antigravity** (Google DeepMind): нативне керування вікнами без фонового навантаження на процесор (`0.0% CPU`), апаратний ефект Джина, розумне завершення процесів зі збереженням вкладок, білий список винятків та напівпрозорий інтерфейс у дусі macOS.

---

### ✨ У дії (`1080p`)

<div align="center">

#### 1. Живий інтерфейс і плавні переходи
*Напівпрозоре скло під колір шпалер, плавна зміна висоти вкладок і приємний відгук елементів*
<br/><br/>
<img src="assets/demo_ui_flow_mono_uk.gif" width="860" alt="DockFlow — Живий інтерфейс і плавні переходи" />

<br/><br/>

#### 2. Ефект Джина в Доку
*Повторний клік по активній програмі в Доку плавно згортає та розгортає вікно*
<br/><br/>
<img src="assets/demo_dock_minimize_mono_uk.gif" width="860" alt="DockFlow — Ефект Джина в Доку" />

<br/><br/>

#### 3. Повне закриття (`⌘Q`) та винятки
*Червоний хрестик завершує програму повністю зі збереженням вкладок, а месенджери й плеєри залишаються працювати у фоні*
<br/><br/>
<img src="assets/demo_quit_on_close_mono_uk.gif" width="860" alt="DockFlow — Закриття по хрестику та винятки" />

</div>

<details>
<summary><b>📸 Скріншоти всіх вкладок окремо (натисніть, щоб відкрити)</b></summary>
<br/>
<p align="center">
  <img src="assets/screenshots/tab_rules_mono_uk.png" width="280" alt="DockFlow — Правила" />
  &nbsp;
  <img src="assets/screenshots/tab_exclusions_mono_uk.png" width="280" alt="DockFlow — Винятки" />
  &nbsp;
  <img src="assets/screenshots/tab_system_mono_uk.png" width="280" alt="DockFlow — Система" />
</p>
</details>

---

### 📌 Навіщо потрібен DockFlow?

У macOS робота з вікнами часто потребує зайвих дій — особливо якщо ви звикли до логіки Windows або хочете менше рутини:

1. **Клік по іконці в Доку не згортає вікно:** якщо програма вже активна, повторний клік по ній нічого не робить.
2. **Червоний хрестик не закриває програму:** вікно зникає, але процес і крапка під іконкою залишаються в пам’яті до натискання `⌘ + Q`.
3. **Винятки для фонових програм:** браузери й редактори зручно закривати повністю, але `Telegram`, `Discord`, `Spotify` або `Музика` мають спокійно залишатися у фоні.

---

### 🚀 Можливості

| Можливість | Опис |
|---|---|
| 🪟 **Живе матове скло** | Напівпрозора панель із рядка меню м’яко підлаштовується під кольори шпалер і вікон позаду, з плавною появою та зміною висоти між вкладками. |
| 🪄 **Ефект Джина в Доку** | Клік по активній програмі в Доку згортає вікно з анімацією, наступний клік — повертає назад. |
| ❌ **Закриття по хрестику (`⌘Q`)** | При закритті останнього вікна програма завершується повністю, звільняючи пам’ять. |
| 🛡️ **Список винятків** | Швидке додавання в 1 клік (`Telegram`, `Discord`, `Spotify`, `Музика`) або вибір будь-яких програм з диска. |
| 🖱️ **Клік коліщатком по Доку** | Налаштовувана дія на середню кнопку миші: **Нове вікно (`⌘N`)**, **Закрити (`⌘Q`)**, **Сховати (`⌘H`)** або **Вимк**. |
| 📳 **Тактильний відгук (Haptic)** | М’який вібровідгук трекпада Force Touch при згортанні та закритті вікон. |
| 💾 **Збереження сесій** | Браузери (`Safari`, `Chrome` тощо) коректно запам’ятовують відкриті вкладки перед виходом. |
| 🔄 **Автооновлення в програмі** | Перевірка нових релізів на GitHub з автоматичною перевіркою контрольної суми `SHA-256`. |
| 🌐 **4 мови та 0.0% CPU** | Українська, English, Русский, 简体中文. Подієва архітектура без фонових опитувань не витрачає заряд батареї. |

---

### 📦 Встановлення

1. Завантажте **`DockFlow-Installer.dmg`** у розділі [Releases](https://github.com/minosssh1/DockFlow/releases).
2. Відкрийте образ і перетягніть **DockFlow** у папку **Програми (Applications)**.
3. Запустіть програму — іконка з’явиться у верхньому рядку меню.
4. Під час першого запуску надайте дозвіл у:  
   `Системні параметри → Приватність і безпека → Універсальний доступ`.

---

### 💬 Зворотний зв’язок і баги

Знайшли помилку, маєте ідею для нової функції або хочете залишити відгук?

- 🐞 **[Повідомити про баг](https://github.com/minosssh1/DockFlow/issues/new?template=bug_report.yml)** — вкажіть версію **DockFlow**, версію **macOS** і кроки відтворення. Для точної діагностики можна увімкнути **«Діагностичний журнал»** у вкладці **Система** та додати логи з `~/Library/Logs/DockFlow/`.
- 💡 **[Запропонувати ідею або залишити відгук](https://github.com/minosssh1/DockFlow/issues/new?template=feature_request.yml)** — або перегляньте [відкриті Issues](https://github.com/minosssh1/DockFlow/issues).

---

### 📄 Ліцензія та подяки

- **Оригінальний проєкт:** Copyright © 2025 **[JackTonyMa](https://github.com/JackTonyMa)** (*DockMinimizer*).
- **DockFlow:** Copyright © 2026 **[minosssh1](https://github.com/minosssh1)** · Розроблено спільно з **Antigravity** (Google DeepMind).
- Ліцензія: **MIT License**.
