# Plan: #266 feat(claude): /orchestrate drives workers through Rex instead of Herdr (hc)
Spec: n/a (tooling) · antes: #68 (`hc`), #79 (space por worker), #83/#87/#90 (MAIN) · `rex skill show` (guía de Rex
para agentes) · `rex <cmd> --help`, `rex api describe com.superlogical.terminal.program_status --json`

Model: sonnet. Fuera de alcance: `rex skill setup` (toca `~/.claude` global; se lo propongo a Ander aparte), los planes
históricos de `docs/plans/` y `CHANGELOG.md` (no se reescriben), cualquier código Odin.

## Correspondencia (comprobada en el servidor, Rex 1.0.1)
| Herdr (`hc`) | Rex |
| --- | --- |
| `hc run --bg --outlive-parent --name w-<slug> --cwd <wt> --label herdr.space=sp… claude …` | `rex new w-<slug> -c <wt> --window w-<slug> --json -- claude --model <m> --permission-mode auto "/start-task …"` (una **sesión** Rex por worker; vive en el servidor Rex, no depende de MAIN) |
| space de Herdr (`./build.sh space-id`) | la propia sesión `w-<slug>` → `space-id` se elimina |
| `hc get … .status.state` | `rex block call -s w-<slug> -b <block> program_status` → `.records[0].state` (`idle|working|done|blocked|error`, `kind` en `blocked`); Claude Code ya lo publica (OSC 7501) |
| `hc wait` | eventos `program_status_changed` de `rex events -s w-<slug> --json` (envuelto en `./build.sh worker-wait`) |
| `hc read --lines N` | `rex capture -s w-<slug> --trim --unwrap \| tail -n N` |
| `hc send w-<slug> "…"` | `rex send -s w-<slug> '…'` + `rex send-key -s w-<slug> enter` |
| `hc kill` + `hc rm` | `rex kill w-<slug>` |
| `hc ls` | `rex ls --json` (los workers son las sesiones `w-*`) |
| `$HC_TERMINAL_ID` (§0) | `$REX_BLOCK` no vacío y `rex whoami --json` responde |
Verificar cada fila con `--help` antes de escribirla en la skill (p. ej. si `capture`/`send`/`block call` resuelven el
bloque con solo `-s` cuando la sesión tiene un bloque; si no, guardar `.initial_windows[0].block_ids[0]` de `rex new
--json` y usar `-b`). Lo que no se confirme, se dice en el PR.

## Pasos
1. **`build.sh`** (tests primero, en `tests/` con un `rex` falso en `PATH` y `tests/lib/sandbox.sh`):
   - quitar `space-id` (función, `case`, usage);
   - `worker-state <w-name>`: imprime el estado del root record de `program_status` (vacío/sin records → `unknown`;
     sesión inexistente → error, salida ≠ 0);
   - `worker-wait <w-name> [--for DUR]`: si el estado ya no es `working`, lo imprime y sale; si no, sigue
     `rex events -s <w-name> --json` hasta un `program_status_changed` con estado ≠ `working` (imprime el estado) o hasta
     el plazo (imprime `timeout`, salida 0, como `hc wait`). Sin sleep ni polling. Rechaza nombres que no empiecen por
     `w-` (así la regla `allow` no abre otras sesiones).
   Tests: estados `idle|done|blocked|error`, `working` → evento → `done`, plazo → `timeout`, nombre sin `w-`, sesión
   que no existe, `jq`/`rex` ausentes.
2. **`.claude/settings.json`**: quitar las reglas `hc` (allow y el deny de `--force`); `allow`: `rex ls`, `rex ls *`,
   `rex whoami *`, `rex new w-* *`, `rex capture -s w-*`, `rex send -s w-* *`, `rex send-key -s w-* enter`,
   `rex kill w-*`, `./build.sh worker-state w-*`, `./build.sh worker-wait w-*` (y el `block call … program_status` si
   hace falta fuera del script). `send-key` con otras teclas, `rex do`, `rex api call` y `rex run` **no** van en
   `allow` (equivalen a `hc keys`/`hc exec`). Ajustar el formato exacto de cada regla a cómo casa Claude Code (probar
   cada una lanzando el comando en el worktree).
3. **`.claude/skills/orchestrate/SKILL.md`**: §0 (entorno: Opus, `$REX_BLOCK`, sesión por worker, ≤3), §2 (lanzar con
   `rex new`, confirmar arranque con `rex capture` y `worker-state`), §3 (vigilar con `worker-wait`; `blocked` con
   `kind=permission` → escalar, nunca `send-key` por él), §4 (`rex send`), §4b (`rex kill` antes de
   `worktree-remove`), §4c (los workers viven en el servidor Rex: `/clear` no los mata), Reglas (riesgo residual: `rex
   new w-*` puede arrancar cualquier programa → convención: solo `claude`).
4. **`docs/ai-workflow.md`** (tabla de modelos, «Orquestación (MAIN + Rex)», reglas `allow`, «Reanudar MAIN») y
   **`CLAUDE.md`** (línea de `/orchestrate`: `rex` en vez de `hc`; comandos de `build.sh`: quitar `space-id` si
   aparece, añadir `worker-state|worker-wait`). Sin mencionar Herdr salvo una línea «antes: Herdr (#68, #79)».
5. `tests/hooks/guard-bash.test.sh`: los dos casos con `hc` pasan a `rex` (mismo propósito: un comando permitido y
   un texto con `git push origin main` dentro de un `send` que el guard no debe confundir con un push).
6. `changelog.d/266-orchestrate-rex.md`. `./build.sh ci`.
7. Humo real en el worktree (Rex está en este servidor): `rex new w-smoke-266 -c <wt> -- sh -c 'printf …; exec sleep
   300'`, `worker-state`, `rex capture`, `rex send`, `rex kill`; y `worker-wait` contra una sesión `claude` corta si es
   viable. Salida en el PR.

## Ficheros a tocar
`build.sh`, `tests/build/worker-wait.test.sh` (o donde vivan los tests de `build.sh`; comprobar), `.claude/settings.json`,
`.claude/skills/orchestrate/SKILL.md`, `docs/ai-workflow.md`, `CLAUDE.md`, `tests/hooks/guard-bash.test.sh`,
`changelog.d/266-orchestrate-rex.md`, este plan. No: `.github/`, `reference/`, `tests/golden/`, `src/`.

## Tests a escribir primero
`worker-state`/`worker-wait` con `rex` falso (todos los estados, evento, plazo, nombre inválido, sesión ausente);
`space-id` desaparece del usage (si hay test del usage, actualizarlo).

## Riesgos
- **Reglas `allow` demasiado anchas**: `rex send -s w-* *` deja escribir cualquier texto a un worker, igual que antes
  `hc send w-*`; `send-key` solo `enter`. Nada de `rex do`/`api call`/`run`.
- **Estado ausente**: si un `claude` no publica OSC 7501 (versión antigua), `worker-state` da `unknown`; la skill lo trata
  como «no envíes nada, lee la pantalla», como el estado ausente de `hc`.
- **`rex events` cortado** (servidor reiniciado): `worker-wait` sale con error y la skill vuelve a esperar.
- Bootstrap: este mismo worker lo lanza MAIN a mano con `rex new` (la skill aún dice `hc`); se dice en el PR.

## Criterio de hecho
`./build.sh ci` y CI verdes con los tests nuevos (rojos primero); humo real con Rex en el PR; ninguna referencia a `hc`
fuera de planes históricos y `CHANGELOG.md` (`grep`); `code-reviewer` (sonnet) sin bloqueantes; changelog al día.
