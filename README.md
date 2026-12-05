# Groki

A tamagotchi-style [Grok Bot](https://grok.com) companion for Apple Watch, iPhone and the watch face. You talk or type on the watch; Grok Bot replies; Groki’s face changes with the mood of the answer.

Built with Grok Bot, SwiftUI and WatchConnectivity. There are no baked-in credentials: you enter your webhook, bearer key and ntfy topic on the iPhone, and they stay in the Keychain on each device.

<p>
  <img src="Capturas/Groki-v6-reloj.png" alt="Groki on Apple Watch" width="280">
  <img src="Capturas/Groki-v3-iphone.png" alt="Groki on iPhone" width="280">
  <img src="Capturas/Groki-escribir.png" alt="Writing to Groki on the watch" width="280">
</p>

![Groki character](Capturas/Groki-v4-azul.png)

A short animation of the face is in [`Capturas/Groki-azul-animado.mp4`](Capturas/Groki-azul-animado.mp4).

## How it works

```
Apple Watch (Groki)                 iPhone                    Grok Bot                 ntfy.sh
───────────────────                 ──────                    ────────                 ──────
dictate or type
        │
        │  audio (optional)
        │  WatchConnectivity
        ▼
                          on-device Spanish
                          speech-to-text
        │
        ▼
POST JSON
{ action, text, replyId, sentAt }
Authorization: Bearer <key>  ──────────────────────────────────►  routine webhook
                                                                      │
                                                                      │  thinks, replies
                                                                      ▼
                                                                 publish JSON
                                                                 { replyId, text, mood }
                                                                                      │
        ◄─────────────────────────────────────────────────────────────────────────────┘
        poll / read topic
        show text + mood
        (happy, thinking, sad,
         sleepy, surprised, love)
```

1. On the watch you tap Groki’s face to talk, or use the keyboard to type (up to 500 characters). Voice can also be recorded on the watch and transcribed on the paired iPhone, on-device, in Spanish.
2. Groki sends `POST` JSON to your **Grok Bot routine webhook**, with `Authorization: Bearer <key>` and the same key in the `X-Automation-Key` header:
   ```json
   {
     "action": "talk",
     "text": "What time is it in Madrid?",
     "replyId": "a unique id for this request",
     "sentAt": "2026-12-05T12:00:00Z"
   }
   ```
   `action` is `talk` for a message, or `ping` for the connection test from the iPhone.
3. Your Grok Bot routine answers, then **publishes** a JSON payload to your **ntfy.sh** topic:
   ```json
   {
     "replyId": "the same id",
     "text": "It's noon in Madrid.",
     "mood": "happy"
   }
   ```
   `mood` is one of: `happy`, `thinking`, `sad`, `sleepy`, `surprised`, `love`.
4. The watch (and iPhone) poll that topic, keep only the reply whose `replyId` matches the request, and update Groki’s face.

The iPhone app is the setup screen: paste the webhook URL, the bearer key and the ntfy topic name (the name only, not the full `https://ntfy.sh/...` URL). WatchConnectivity copies the configuration to the watch. A “Probar conexión” button sends a `ping` and waits for a real reply on the topic, not just HTTP 200.

## What’s in this repo

| Path | Role |
| --- | --- |
| `MiMascota.xcodeproj/` | Xcode project (iPhone, Watch App, widget, tests) |
| `MiMascota/` | iPhone app: connection UI |
| `GrokiWatch/` | watchOS app: character, voice, typing, history, notifications |
| `GrokiWidget/` | Circular and rectangular watch-face complications |
| `Shared/` | Request/reply protocol, HTTPS client, Keychain, WatchConnectivity |
| `Tests/` | Unit tests with a fake network transport |
| `Capturas/` | Screenshots (and a short animation) |
| `Instrucciones.txt` | Step-by-step setup guide in Spanish |
| `Config.example.txt` | Placeholder connection values (copy to gitignored `Config.txt`) |
| `Tools/` | Helper to render the app icon from the SwiftUI character |

Older pet-game files (`PetModel.swift`, `PetStore.swift`, `NotificationManager.swift`, `Tests/ModelChecks.swift`) are kept in the tree but are no longer compiled into the apps.

Requirements: **iOS 17+**, **watchOS 10+**, a paired Apple Watch, Xcode, and an Apple Developer team. Bundle IDs in the project are the generic `com.example.mimascota` family; change all three together if Xcode says they are taken (see `Instrucciones.txt`).

## Setup

1. Clone this repository and open `MiMascota.xcodeproj` in Xcode.
2. For the **MiMascota**, **Watch App** and **GrokiWidget** targets, choose your Team and enable *Automatically manage signing*.
3. Run the **MiMascota** scheme on your iPhone, then the **Watch App** scheme on your Apple Watch (watch unlocked and near the phone).
4. Copy `Config.example.txt` to `Config.txt` and fill in your values for your own notes. **Do not commit `Config.txt`.** Then enter the same three values in the iPhone app:
   - `GROKI_WEBHOOK_URL` — HTTPS URL of your Grok Bot routine webhook
   - `GROKI_WEBHOOK_KEY` — bearer token
   - `GROKI_NTFY_CHANNEL` — ntfy topic **name** only
5. Tap **Probar conexión** and wait until the app confirms that Groki actually replied on the topic.
6. Open Groki on the watch. To put the face on the watch face: press and hold the face, tap Edit, add the Groki complication.

### Grok Bot routine (server side)

You need a Grok Bot routine that:

- Accepts the webhook `POST` described above (validate the bearer token).
- Treats `action: "ping"` as a short connection test and `action: "talk"` as a user message.
- Publishes `{ "replyId", "text", "mood" }` to the same ntfy topic the watch is polling, with the **same** `replyId`.

Never put the webhook URL, the bearer token or the topic name in source control.

## License

[MIT](LICENSE) © 2026 Luis Miguel García

---

# Español

**Groki** es un compañero al estilo tamagotchi para Apple Watch, iPhone y la esfera del reloj, hecho con Grok Bot. Hablas o escribes en el reloj; Grok Bot responde; la cara de Groki cambia según el ánimo de la respuesta (`happy`, `thinking`, `sad`, `sleepy`, `surprised`, `love`).

No hay claves dentro del código. En el iPhone, en *Conectar con mi asistente*, pegas tres datos y se quedan en el Keychain de cada dispositivo:

1. la URL HTTPS del webhook de tu rutina de Grok Bot
2. la clave (se envía como `Authorization: Bearer …` y en la cabecera `X-Automation-Key`)
3. solo el **nombre** del canal de ntfy.sh, no la dirección completa

El reloj dicta o escribe un mensaje y hace `POST` de un JSON `{ action, text, replyId, sentAt }` al webhook. La rutina de Grok Bot publica la respuesta `{ replyId, text, mood }` en el tema de ntfy. El reloj lee ese tema, se queda solo con la respuesta de su `replyId` y actualiza la cara.

Copia `Config.example.txt` a `Config.txt` para tus notas (ese archivo no se sube a git) e introduce los mismos valores en la app. La guía detallada, en español, está en [`Instrucciones.txt`](Instrucciones.txt): firma en Xcode, instalación, voz con el iPhone bloqueado, teclado, esfera y pruebas.

Licencia MIT © 2026 Luis Miguel García.
