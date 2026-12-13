# Отключение Nova в Firefox

Скрипт на Python 3 отключает интерфейс Nova через Firefox AutoConfig: создаёт
`defaults/pref/autoconfig.js` и `mozilla.cfg` в каталоге установки и блокирует
параметр `browser.nova.enabled` со значением `false` для всех профилей этой
установки Firefox.

Закройте Firefox и запустите скрипт из этого каталога:

```sh
python3 disable_nova.py
```

На Windows используйте `py disable_nova.py` в командной строке, запущенной от
имени администратора. На Linux и macOS для системной установки может
потребоваться `sudo python3 disable_nova.py`.

Скрипт ищет стандартные установки Windows, macOS и Linux. Если Firefox находится
в другом месте или найдено несколько установок, укажите нужную явно:

```sh
python3 disable_nova.py --firefox-dir /opt/firefox
python3 disable_nova.py --firefox-dir /Applications/Firefox.app
```

На Windows пример: `py disable_nova.py --firefox-dir "C:\Program Files\Mozilla Firefox"`.
На macOS также можно указать каталог `Firefox.app/Contents/Resources`.
Скрипт проверяет наличие исполняемого файла Firefox и `omni.ja`. Установки
Snap и Flatpak не поддерживаются: их файлы обычно недоступны для записи или
заменяются при обновлении.

Существующие файлы с другим содержимым скрипт не перезаписывает. Если уже
используется другая конфигурация AutoConfig, настройте её вручную. После
выполнения перезапустите Firefox. Обновление Firefox может удалить эти файлы;
при необходимости запустите скрипт снова. Mozilla может изменить или удалить
параметр `browser.nova.enabled` в будущих версиях Firefox.

Для отмены удалите созданные скриптом `mozilla.cfg` и
`defaults/pref/autoconfig.js` и перезапустите Firefox.