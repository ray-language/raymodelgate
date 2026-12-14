# raymodelgate

Una sola puerta para todas las apps que hablan con un modelo de lenguaje, escrita en
[raylang](https://github.com/ray-language/raylang). Las apps apuntan su cliente al gateway con un
token propio. El gateway pone la clave real, elige el proveedor, prueba el siguiente si uno
falla, quita los secretos del prompt, apunta lo que cuesta cada respuesta y corta a la app que se
pasa de su presupuesto del día.

Habla los dos dialectos que habla el paquete [`llm`](https://github.com/ray-language/llm) y los
deja pasar sin traducir: `POST /v1/messages` (Anthropic) y `POST /v1/chat/completions` (OpenAI y
compatibles). Así cualquier app de raylang lo usa sin cambiar código:

```rust
var c = llm.for_anthropic("claude-opus-5-5", env("RAYMODELGATE_TOKEN").unwrap_or(""));
c.base_url = "http://127.0.0.1:4100";
// o, con el dialecto de OpenAI:
let o = llm.for_endpoint("http://127.0.0.1:4100/v1", "gpt-5.1", token);
```

Y lo mismo un SDK oficial (`ANTHROPIC_BASE_URL`, `OPENAI_BASE_URL`) o `curl`.

## Qué hace

| | |
|---|---|
| Tokens por app | `raymodelgate token <app>` da un token y su hash; el config guarda solo el hash (SHA-256). Valen `x-api-key` y `Authorization: Bearer` |
| Rutas con respaldo | cada modelo es una lista de `upstream:modelo`; un 408, 429 o 5xx, un error de conexión o una clave que falta pasan al siguiente. Si todos fallan, el cliente recibe la respuesta del último (un 429 sigue siendo un 429 para su lógica de reintentos) |
| Proveedores | los presets de `llm` (`anthropic`, `openai`, `openrouter`, `groq`, `ollama`…) o `dialect` + `base_url`. La clave sale de la variable de entorno `key_env` en cada petición |
| Streaming | el SSE pasa trozo a trozo según llega; el gateway lo mide por el camino con los ensambladores de `llm`. En OpenAI añade `stream_options.include_usage` para poder cobrar |
| Coste | precio por millón de tokens (entrada, salida, lectura de caché, escritura de caché) por modelo; cada petición queda en SQLite con tokens, coste, latencia, upstream y saltos |
| Presupuesto | `budget_usd` por app y día UTC: al gastarlo, 429 en el formato de su dialecto |
| Secretos | claves de Anthropic, OpenAI, AWS, GitHub, Slack y Google, y bloques PEM de clave privada: `redact` los cambia por `[REDACTED:<tipo>]`, `block` rechaza la petición, `off` no mira |
| Modelos por app | `models = ["claude-*", "local"]`; `GET /v1/models` lista solo los que la app puede usar |
| Métricas | líneas statsd a [raystat](../raystat) si se configura `server.statsd` |
| Informe | `raymodelgate usage [--day …]` en la terminal, `GET /admin/usage?day=…` con el token de administración |

Los errores salen en el formato del dialecto del cliente (`{"type":"error","error":{…}}` o
`{"error":{…}}`), así que los SDK los muestran como errores del proveedor.

## Uso

```
cp raymodelgate.example.toml raymodelgate.toml   # y rellena tokens y precios
make build
./raymodelgate token raycode     # pega el hash en [apps.raycode]
ANTHROPIC_API_KEY=… ./raymodelgate serve
./raymodelgate usage
./raymodelgate fake 0            # un proveedor falso de los dos dialectos, para probar sin clave
```

```
make test           # 19 tests en la VM: el cliente llm → el gateway → un proveedor falso
make test-native    # los mismos, como binarios nativos
```

## Estado

| | |
|---|---|
| raylang | 1.27.134 · `llm` 0.2.2 · `net` 0.18.3 · `db` 0.13.0 |
| Tests | 19/19 VM y nativo (8 unitarios, 11 de extremo a extremo sobre puertos efímeros) |
| Binario nativo | probado a mano con `curl` y el proveedor falso: stream, redacción, coste e informe |
| Proveedor real | sin probar todavía contra la API de Anthropic u OpenAI |

Lo que viene (v2): claves desde [rayvault](../rayvault) en vez del entorno, caché de respuestas,
traducción entre dialectos (un modelo de Anthropic detrás de `/v1/chat/completions`, con `llm`
como modelo común) y límites por minuto además del presupuesto diario.

## Hallazgos de dogfood

En `../findings/open/raymodelgate-1.27.134.md`:

- **#593 [B]** Nativo: un `var` capturado por `spawn` no compila; el error sale de rustc
  (`Rc<RefCell<i64>>` no es `Send`). Rodeo: copiarlo a un `let` antes del `spawn`.
- **#594 [B]** `std/regex`: el motor propio lee `\b` y `\B` como las letras, sin error. Un filtro
  de secretos con `\b` no encontraba nada.
- **#595 [D/E]** `llm`: `Usage.input_tokens` significa cosas distintas en cada dialecto (con o
  sin la caché) y las escrituras de caché de Anthropic no aparecen, aunque `llm` activa la caché
  por defecto. El gateway lee lo que falta del JSON.

Lo que funcionó a la primera: los parsers y ensambladores de stream de `llm` (`llm/anthropic`,
`llm/openai`) usados fuera de su cliente, `net/sse.decode` sobre trozos arbitrarios,
`webserver.stream_response` como tubería y `json.parse_doc` para cambiar el modelo sin tocar el
resto del cuerpo.
