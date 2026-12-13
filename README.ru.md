<p align="center">
  <a href="README.md">English</a> &nbsp;·&nbsp; <strong>Русский</strong> &nbsp;·&nbsp; <a href="README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="docs/media/hero-ru.png">
    <img src="docs/media/hero-ru.gif" width="100%" alt="WindowLayout для Mac. Иллюстрация возврата открытых окон на свои места после подключения монитора.">
  </picture>
</p>

<p align="center"><strong>Сохрани раскладку окон и возвращай её в один клик.</strong></p>

<p align="center">
  <a href="https://github.com/sylpht/WindowLayout/releases/download/v1.1.2/WindowLayout.dmg"><img src="docs/media/download-ru.svg" alt="Скачать WindowLayout 1.1.2 для Mac (стабильная версия, DMG)" width="202"></a>
  &nbsp;
  <a href="https://github.com/sylpht/WindowLayout/releases"><img src="docs/media/test-ru.svg" alt="Открыть тестовые сборки WindowLayout на GitHub" width="108"></a>
</p>

<p align="center">macOS 13+ &nbsp;·&nbsp; Apple silicon и Intel &nbsp;·&nbsp; Бесплатно &nbsp;·&nbsp; <a href="LICENSE">MIT</a></p>

## Попробуй на двух окнах

1. **Установи WindowLayout.** Открой [DMG версии 1.1.2](https://github.com/sylpht/WindowLayout/releases/tag/v1.1.2), перетащи приложение в «Программы» и запусти оттуда.
2. **Дай доступ.** В настройках macOS открой «Конфиденциальность и безопасность» → «Универсальный доступ». Включи WindowLayout, чтобы он мог определять положение окон и перемещать их.
3. **Сохрани и проверь.** Поставь браузер и заметку рядом. В меню выбери «Сохранить новое расположение…» и назови его «Работа». Передвинь окна и нажми «Работа» в меню.

Стабильная версия 1.1.2 и тестовые сборки RC4–RC6 не проходили нотарификацию Apple. Если macOS блокирует запуск, прочитай [рекомендации Apple](https://support.apple.com/en-us/102445). Разрешай доступ только приложениям, которым доверяешь.

<details>
<summary>Установка стабильной версии через Homebrew</summary>

```bash
brew install --cask sylpht/tap/windowlayout
```

Для обновления выполни `brew upgrade --cask windowlayout`. После замены приложения macOS может снова запросить Универсальный доступ.

</details>

<details>
<summary>Почему macOS снова просит доступ после обновления?</summary>

Проверь, что приложение запущено из «Программ». При смене подписи у запущенной копии может не быть доступа, даже если переключатель включён. В RC4 и более новых версиях выбери «Помощь» → «Диагностика…», чтобы проверить доступ. Если приложения нет в списке, в RC5 и RC6 выбери «Нет в списке?» → «Запросить доступ». Подтверди запрос в macOS.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/media/access-ru-dark.png">
  <img src="docs/media/access-ru-light.png" width="492" alt="Пример из сборки 18. Подсказка «Нет в списке?» показывает путь к запущенной копии.">
</picture>

[Подробнее об обновлениях и доступе на английском](docs/guide.md#access-after-an-update)

</details>

## Один набор мониторов, несколько раскладок

Для одних и тех же экранов можно сохранить «Работу» и «Звонки» и переключаться между ними по названию. В версии 1.1.2 включи «Автовосстановление при подключении», чтобы WindowLayout попробовал вернуть окна при повторном подключении тех же мониторов.

- **Stage Manager** приостанавливает автовосстановление. Вручную можно выбрать расположение в меню.
- **Рабочие столы Spaces** не сохраняются. WindowLayout перемещает открытые окна, пропускает свёрнутые и полноэкранные. Закрытые приложения нужно открыть самостоятельно.
- **Приватность** — раскладки хранятся на Mac, синхронизация с iCloud отключена по умолчанию. Чтобы убрать из новых раскладок названия документов и вкладок, включи «Не сохранять заголовки окон».

## Какую версию выбрать

| Версия | Возможности |
| --- | --- |
| [1.1.2 · Стабильная](https://github.com/sylpht/WindowLayout/releases/tag/v1.1.2) | Для повседневного использования. Расположения с названиями, сочетания клавиш и автовосстановление при подключении. |
| [1.1.3 RC4 · Сборка 14](https://github.com/sylpht/WindowLayout/releases/tag/v1.1.3-rc.4) | Для проверки выборочного восстановления, диагностики и повторных попыток после сна или перезапуска. Сначала сделай резервную копию расположений. |
| [1.1.3 RC5 · Сборка 23](https://github.com/sylpht/WindowLayout/releases/tag/v1.1.3-rc.5) | Сначала сделай резервную копию раскладок. Проверь, вернулись ли окна на свои места и восстановились ли размеры. |
| [1.1.3 RC6 · Сборка 25](https://github.com/sylpht/WindowLayout/releases) | После выхода проверь предупреждение Stage Manager по **⌘⇧⌥S**. Выбери «Отмена», чтобы оставить раскладки без изменений. |

### Оставь «Почту» на месте

Уже в RC4 можно выбрать окна для восстановления. В этом примере выбраны четыре окна из пяти. «Почта» останется на месте. Ниже показан **интерфейс сборки 18** на вымышленных данных. Слева схема меню, справа снимок окна предпросмотра.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/media/menu-ru-dark.png">
    <img src="docs/media/menu-ru-light.png" width="34%" alt="Схема меню сборки 18 с выделенным пунктом «Предпросмотр и выбор окон»">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/media/preview-ru-dark.png">
    <img src="docs/media/preview-ru-light.png" width="63%" alt="Предпросмотр в сборке 18. На двух экранах выбраны четыре окна, «Почта» исключена.">
  </picture>
</p>

[Рассмотреть меню](docs/media/menu-ru-light.png) · [Увеличить предпросмотр](docs/media/preview-ru-light.png)

<details>
<summary>Как выбрать между WindowLayout, Rectangle и Stay</summary>

| Приложение | Когда пригодится |
| --- | --- |
| **WindowLayout** | Хочешь бесплатно сохранять несколько расположений для каждого набора мониторов. Важен открытый исходный код. |
| [Rectangle](https://rectangleapp.com/) | Хочешь разместить активное окно в части экрана с помощью клавиш или перетаскивания. [Rectangle Pro](https://rectangleapp.com/pro) также поддерживает раскладки приложений. |
| [Stay](https://cordlessdog.com/stay/) | Хочешь запомнить позиции окон для разных сочетаний дисплеев и автоматически возвращать их при смене конфигурации. |

</details>

## Помоги проверить два внешних монитора

Анимация в начале страницы иллюстрирует принцип работы. В [issue №2](https://github.com/sylpht/WindowLayout/issues/2) ждём результатов на MacBook с двумя внешними мониторами. В RC5 или RC6 сначала перемести окна на текущем рабочем столе, измени их размеры и восстанови раскладку вручную. Затем отдельно проверь сон и пробуждение, перезапуск приложения и переподключение мониторов. Пройди [шаги проверки](docs/restore-diagnostics.md) и укажи версию macOS, номер сборки и результат. Удали личные данные из логов перед отправкой.

[Сообщить об ошибке](https://github.com/sylpht/WindowLayout/issues/new/choose) · [Собрать из исходников](docs/guide.md#development) · [Участие в проекте](CONTRIBUTING.md) · [Безопасность](SECURITY.md) · [Тесты](https://github.com/sylpht/WindowLayout/actions/workflows/ci.yml)
