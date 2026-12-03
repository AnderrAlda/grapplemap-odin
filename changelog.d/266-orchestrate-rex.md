### Changed
- `/orchestrate` drives its workers through Rex (one `w-<slug>` session per worker) instead of Herdr's `hc` (#266).

### Added
- `./build.sh worker-state <w-name>`, `worker-wait <w-name> [--for DUR]` and `worker-kill <w-name>`: a worker's program status, an event-driven wait for it, and a single-session kill (#266).

### Removed
- `./build.sh space-id` and the `hc` permission rules (#266).
