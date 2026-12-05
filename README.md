# Groki

A tamagotchi-style [Grok Bot](https://grok.com) companion for Apple Watch, iPhone and the watch face. Press and hold, talk, let go: Grok Bot works on it, you watch each step it takes, and Groki reads the answer aloud while its face changes with the mood of the reply.

Built with Grok Bot, SwiftUI, WatchConnectivity, App Intents and WidgetKit. There are no baked-in credentials: you enter your webhook, bearer key and ntfy topic on the iPhone, and they stay in the Keychain on each device.

<p>
  <img src="Capturas/Groki-v6-reloj.png" alt="Groki on Apple Watch" width="280">
  <img src="Capturas/Groki-v3-iphone.png" alt="Groki on iPhone" width="280">
  <img src="Capturas/Groki-escribir.png" alt="Writing to Groki on the watch" width="280">
</p>

![Groki character](Capturas/Groki-v4-azul.png)

A short animation of the face is in [`Capturas/Groki-azul-animado.mp4`](Capturas/Groki-azul-animado.mp4).

## What’s new in v2

| Feature | How it works on the watch |
| --- | --- |
| **Press-and-hold to talk** | Hold anywhere on the home screen (avatar, ticker, background). Start speaking when you feel the tap, release to send. A quick press starts hands-free listening (a 2 s pause ends it) or ends whatever is in progress. |
| **Walkie-talkie mode** | On: release sends at once. Off: you see the transcript and choose *Enviar*, *Repetir* or *Descartar*. |
| **Siri, Action button, Double Tap** | App Shortcut “Habla con Groki” (and “Pregunta a Groki”). On Apple Watch Ultra: Settings › Action Button › Shortcut › *Habla con Groki*. Double Tap (watchOS 11+, Series 9 / Ultra 2 or later) presses the *Hablar* button. |
| **Spoken replies** | Spanish (es-ES) voice via `AVSpeechSynthesizer`; plays on AirPods when they are connected to the watch, on the speaker otherwise. Toggle and speed in settings. Haptic when the reply lands. |
| **Live progress** | Intermediate `status` messages from the routine appear as a ticker under the avatar (e.g. “Buscando vuelos…”) with the *thinking* face; tap it to see every step. Steps are saved with the reply. |
| **Chat history** | Swipe **down** for saved conversations. Open one and tap *Continuar esta conversación*; the next message carries its `conversationId`. A new conversation starts automatically after 4 h of silence, or from *Nueva conversación*. Up to 30 conversations × 80 messages, stored as JSON on the watch. The v1 history file is migrated. |
| **Offline queue** | If the webhook cannot be reached (no network, timeout, HTTP 408/429/5xx) the message is queued and resent with the **same `replyId`**, oldest first, with back-off (10 s → 5 min) while Groki is open. Messages expire after 24 h. |
| **Shortcuts** | Swipe **up** for quick prompts (“¿Qué tengo hoy?”, “Cartelera de hoy”, “Recuérdame…”). A prompt ending in `…` listens and appends what you say. Edit them on the iPhone. |
| **Settings** | Voice on/off, speech rate, walkie-talkie, theme colour (6 colours for the avatar), haptics, show reply on watch face. Editable on the watch and on the iPhone (*Personalizar Groki*); synced both ways, newest wins. |
| **Complications** | Circular, corner, inline and rectangular. They show Groki’s current mood, the current step or last reply (hidden when the watch is locked), queued messages, and open dictation when tapped (`groki://talk`). |

All UI strings are in Spanish.

## How it works

```
Apple Watch (Groki)                 iPhone                    Grok Bot                 ntfy.sh
───────────────────                 ──────                    ────────                 ──────
hold, talk, release
        │  audio (WatchConnectivity)
        ▼
                          on-device Spanish
                          speech-to-text
        │
        ▼
POST JSON
{ action, text, replyId, sentAt,
  conversationId }
Authorization: Bearer <key>  ──────────────────────────────────►  routine webhook
                                                                      │
                                                    (optional, 0..n)  │ publish
                                                    { replyId, type: "status", text }
                                                                      │ publish
                                                    { replyId, type: "final", text, mood }
                                                                                      │
        ◄─────────────────────────────────────────────────────────────────────────────┘
        poll the topic every 2 s
        show steps, then the reply + mood, speak it
```

### Request (watch → webhook)

`POST` JSON to your **Grok Bot routine webhook**, with `Authorization: Bearer <key>` and the same key in the `X-Automation-Key` header:

```json
{
  "action": "talk",
  "text": "Busca vuelos a Roma para el viernes",
  "replyId": "6F1C…-UUID",
  "sentAt": "2026-12-05T12:00:00Z",
  "conversationId": "A1B2…-UUID"
}
```

- `action` is `talk` for a message, or `ping` for the connection test from the iPhone.
- `conversationId` (**new, optional**) identifies the watch conversation. Messages that continue a conversation share it, so the routine can keep context. It is omitted for `ping`, so v1 routines see exactly the same four fields as before.
- `replyId` is unique per message **and stays the same when a queued message is resent**. If your routine may see the same `replyId` twice (e.g. the first POST timed out after it was received), ignore the duplicate.
- `sentAt` is when the user spoke, even for messages delivered later from the offline queue.
- Any 2xx means “received”. 408, 429 and 5xx (or no connection) make the watch queue and retry. Other statuses (401, 404…) are shown as a failure and not retried.

### Replies (routine → ntfy topic) — status protocol

Publish JSON messages (as the ntfy message body) to the same topic. All messages for a request carry its `replyId`.

**Progress steps (optional, any number, in order):**

```json
{ "replyId": "6F1C…-UUID", "type": "status", "text": "Buscando vuelos…" }
{ "replyId": "6F1C…-UUID", "type": "status", "text": "Comparando precios…" }
```

- Shown as a ticker under the avatar with the *thinking* face (or the `mood` you include, optional). Keep them short: the watch shows ~2 lines and stores up to 140 characters.
- Each step is shown once, even if the watch re-reads the topic.

**Final answer (exactly one):**

```json
{ "replyId": "6F1C…-UUID", "type": "final", "text": "El más barato sale el viernes a las 7:05 por 48 €.", "mood": "happy" }
```

- A message **without `type` is treated as final**, so v1 routines keep working unchanged.
- `mood` is one of `happy`, `thinking`, `sad`, `sleepy`, `surprised`, `love` (unknown → `thinking`; missing on a final → `happy`).
- Messages with any other `type` are ignored (reserved for future use).
- The watch waits up to 3 minutes after the webhook accepts the request.

Example routine step with `curl` (inside your routine, never in this repo):

```sh
curl -d '{"replyId":"'"$REPLY_ID"'","type":"status","text":"Buscando vuelos…"}' "https://ntfy.sh/$TOPIC"
```

## What’s in this repo

| Path | Role |
| --- | --- |
| `MiMascota.xcodeproj/` | Xcode project (iPhone, Watch App, widget, tests) |
| `MiMascota/` | iPhone app: connection UI, *Personalizar Groki* (shortcuts, voice, theme…) |
| `GrokiWatch/` | watchOS app: home + gestures, panels, voice, speech, App Intents |
| `GrokiWidget/` | Watch-face complications (circular, corner, inline, rectangular) |
| `Shared/` | Protocol, HTTPS client, Keychain, WatchConnectivity, settings, history, offline queue, widget snapshot |
| `Tests/` | Unit tests with a fake network transport |
| `Capturas/` | Screenshots (and a short animation) |
| `Instrucciones.txt` | Step-by-step setup guide in Spanish |
| `Config.example.txt` | Placeholder connection values (copy to gitignored `Config.txt`) |
| `Tools/` | Helper to render the app icon from the SwiftUI character |

Older pet-game files (`PetModel.swift`, `PetStore.swift`, `NotificationManager.swift`, `Tests/ModelChecks.swift`) are kept in the tree but are no longer compiled into the apps.

Requirements: **Xcode 16 or later**, **iOS 17+**, **watchOS 10+** (Double Tap needs watchOS 11), a paired Apple Watch and an Apple Developer team. Bundle IDs in the project are the generic `com.example.mimascota` family; change all three together if Xcode says they are taken (see `Instrucciones.txt`).

## Install on your watch from Xcode

1. Clone the repo, `git checkout` the v2 branch (or `main` once merged) and open `MiMascota.xcodeproj`.
2. Select the blue project icon › **TARGETS**. For **MiMascota**, **Watch App** and **GrokiWidget**: *Signing & Capabilities* › choose your **Team**, keep *Automatically manage signing* on.
3. **App Group (for the complication to show mood and last reply).** In *Watch App* and *GrokiWidget* › *Signing & Capabilities* › *App Groups*, make sure the group is ticked. It must be `group.` + your iPhone bundle ID (`group.com.example.mimascota` by default). If you change the bundle IDs, change the group in both entitlements files **and** `GrokiSnapshot.appGroup` in `Shared/GrokiSnapshot.swift`.
   *Free personal team?* Personal teams cannot use App Groups. Remove the *App Groups* capability from both targets (the `−`/trash icon); everything works except that the complication shows the default face instead of the mood and last reply.
4. Connect the iPhone by cable (or same Wi-Fi), unlock it, choose the **MiMascota** scheme and your iPhone, press **Run** (⌘R).
5. Choose the **Watch App** scheme and your Apple Watch (unlocked, on the wrist, near the iPhone), press **Run**. If Xcode asks for Developer Mode, enable it on the device (Settings › Privacy & Security) and restart.
6. In the iPhone app: if Groki was already connected, nothing to re-enter (the Keychain configuration from v1 is kept). Otherwise paste webhook URL, key and topic, then **Probar conexión**. Tap **Activar voz del reloj** once.
7. Optional: *Personalizar Groki* on the iPhone for shortcuts, voice, walkie-talkie, colour; **Guardar y enviar al reloj**.
8. Watch face: press and hold the face › *Edit* › *Complications* › **Groki**.
9. Ultra Action button: watch *Settings › Action Button › Shortcut › Habla con Groki*. Siri: “Habla con Groki”.

## Setup values

Copy `Config.example.txt` to `Config.txt` for your own notes (it is gitignored — **do not commit it**) and enter the same three values in the iPhone app:

- `GROKI_WEBHOOK_URL` — HTTPS URL of your Grok Bot routine webhook
- `GROKI_WEBHOOK_KEY` — bearer token
- `GROKI_NTFY_CHANNEL` — ntfy topic **name** only

Never put the webhook URL, the bearer token or the topic name in source control.

## Known limits

- watchOS suspends apps that are not on screen. Status steps, replies and the offline queue are processed while Groki is open (or briefly after lowering the wrist). Queued messages are retried the next time Groki opens.
- Hold-to-talk records on the watch and transcribes on the paired iPhone (on-device, Spanish), as in v1. Apple Dictation remains available as an alternative from the shortcuts or settings screen.
- The Action button can only run a Shortcut (or workout/dive apps) on watchOS; it opens Groki and starts listening, it cannot record without opening the app.

## License

[MIT](LICENSE) © 2026 Luis Miguel García

---

# Español

**Groki** es un compañero al estilo tamagotchi para Apple Watch, iPhone y la esfera del reloj, hecho con Grok Bot. Mantén pulsado, habla y suelta: Grok Bot se pone a trabajar, ves cada paso que da y Groki te lee la respuesta en voz alta mientras su cara cambia según el ánimo (`happy`, `thinking`, `sad`, `sleepy`, `surprised`, `love`).

## Novedades de la versión 2

- **Mantén pulsado para hablar** en cualquier parte de la pantalla principal; empieza a hablar cuando notes la vibración y suelta para enviar. Un toque rápido escucha sin mantener (una pausa de 2 s termina) o detiene lo que esté en marcha.
- **Modo walkie-talkie**: activado, al soltar se envía; desactivado, ves el texto y eliges *Enviar*, *Repetir* o *Descartar*.
- **Siri, botón Acción y Doble toque**: atajo «Habla con Groki» (y «Pregunta a Groki»). En el Apple Watch Ultra: Ajustes › Botón Acción › Atajo › *Habla con Groki*. Doble toque (watchOS 11 o posterior) pulsa el botón *Hablar*.
- **Respuestas habladas** en español de España, por los AirPods si están conectados al reloj. Interruptor y velocidad en Ajustes. Vibración al llegar la respuesta.
- **Progreso en directo**: los mensajes `status` de la rutina aparecen bajo Groki (p. ej. «Buscando vuelos…») con la cara de pensar; tócalos para ver todos los pasos.
- **Historial**: desliza **hacia abajo** para ver conversaciones guardadas; abre una y pulsa *Continuar esta conversación*. Se envía su `conversationId`. Tras 4 horas sin hablar empieza una nueva.
- **Cola sin conexión**: si no llega al webhook, el mensaje se guarda y se reenvía con el mismo `replyId` cuando vuelve la red (mientras Groki esté abierto).
- **Atajos**: desliza **hacia arriba**. Los que acaban en «…» (como «Recuérdame…») te escuchan y añaden lo que digas. Se editan en el iPhone, en *Personalizar Groki*.
- **Ajustes**: voz, velocidad, walkie-talkie, color de Groki, vibración y respuesta en la esfera; se sincronizan entre iPhone y reloj.
- **Complicaciones** circular, de esquina, en línea y rectangular con el ánimo, el paso actual o la última respuesta (oculta con el reloj bloqueado). Al tocarlas, Groki empieza a escuchar.

## Protocolo de estado para la rutina de Grok Bot

El reloj envía `{ action, text, replyId, sentAt, conversationId }`. `conversationId` es nuevo y opcional. Si llega dos veces el mismo `replyId` (reenvío desde la cola), ignora el duplicado.

La rutina publica en el canal de ntfy, siempre con el mismo `replyId`:

1. Cero o más pasos: `{ "replyId": "…", "type": "status", "text": "Buscando vuelos…" }`
2. Una respuesta final: `{ "replyId": "…", "type": "final", "text": "…", "mood": "happy" }`

Un mensaje **sin `type` cuenta como final**, así que las rutinas de la versión 1 siguen funcionando sin cambios. Otros valores de `type` se ignoran.

## Instalar en tu reloj desde Xcode

1. Abre `MiMascota.xcodeproj` (Xcode 16 o posterior).
2. En **MiMascota**, **Watch App** y **GrokiWidget** › *Signing & Capabilities*: elige tu equipo (*Team*) y deja *Automatically manage signing*.
3. En **Watch App** y **GrokiWidget** comprueba *App Groups* › `group.com.example.mimascota` (o `group.` + tu identificador si lo cambias; cámbialo también en `Shared/GrokiSnapshot.swift`). Con un equipo personal gratuito, elimina la capacidad *App Groups* de ambos: todo funciona, pero la complicación muestra la cara fija.
4. Esquema **MiMascota** + tu iPhone › **Run**. Después esquema **Watch App** + tu Apple Watch › **Run**.
5. En el iPhone, la conexión de la versión 1 se conserva. Si es la primera vez, pega los tres datos y pulsa **Probar conexión** y **Activar voz del reloj**.
6. Personaliza en *Personalizar Groki* y pulsa **Guardar y enviar al reloj**. Añade la complicación desde la esfera (mantén pulsada › Editar).

No hay claves dentro del código. Copia `Config.example.txt` a `Config.txt` para tus notas (no se sube a git). La guía detallada está en [`Instrucciones.txt`](Instrucciones.txt).

Licencia MIT © 2026 Luis Miguel García.
