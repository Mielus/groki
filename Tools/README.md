# Icono de Groki

El icono reutiliza `GrokiCharacter` con la animación desactivada. Es un PNG
RGB opaco de 1024 × 1024, incluido en los catálogos `AppIcon` de iOS y watchOS.
Xcode genera los tamaños que utiliza cada dispositivo.

Para regenerarlo desde la raíz del proyecto en un Mac con Xcode:

```sh
xcrun swiftc -parse-as-library Shared/AssistantProtocol.swift Shared/GrokiSettings.swift GrokiWatch/GrokiCharacter.swift Tools/RenderAppIcon.swift -o /tmp/Groki-render-icon
/tmp/Groki-render-icon MiMascota/Assets.xcassets/AppIcon.appiconset/Groki.png GrokiWatch/Assets.xcassets/AppIcon.appiconset/Groki.png
```

El generador no forma parte de las apps. La cara dentro de la app sigue
dibujándose y animándose con SwiftUI; el icono del lanzador es estático.
