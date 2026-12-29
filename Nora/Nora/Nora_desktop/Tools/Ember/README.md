# Уголёк

Из Nora_desktop с Blender 5.3.1 и общим Tools/pet_studio.py

```sh
BLENDER="$HOME/Applications/Blender.app/Contents/MacOS/Blender"
mkdir -p build/Ember
"$BLENDER" --background --factory-startup --python-exit-code 1 --python Tools/Ember/build_ember.py -- build/Ember
node Tests/Ember/main.mjs build/Ember
cp build/Ember/Ember.glb build/Ember/Ember.png Resources/Pet3D/models/
cp build/Ember/clips.json Tools/Ember/
node Tests/Ember/main.mjs
```

60 кадров/с. Первый кадр Idle используется для прозрачного PNG. Повороты и шаги заданы в локальных координатах скелета.
