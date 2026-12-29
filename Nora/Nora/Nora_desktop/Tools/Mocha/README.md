# Мокка

Из Nora_desktop с Blender 5.3.1 и общим Tools/pet_studio.py

```sh
BLENDER="$HOME/Applications/Blender.app/Contents/MacOS/Blender"
mkdir -p build/Mocha
"$BLENDER" --background --factory-startup --python-exit-code 1 --python Tools/Mocha/build_mocha.py -- build/Mocha
node Tests/Mocha/main.mjs build/Mocha
cp build/Mocha/Mocha.glb build/Mocha/Mocha.png Resources/Pet3D/models/
cp build/Mocha/clips.json Tools/Mocha/
node Tests/Mocha/main.mjs
```

60 кадров/с. Первый кадр Idle используется для прозрачного PNG. Повороты и шаги заданы в локальных координатах скелета.
