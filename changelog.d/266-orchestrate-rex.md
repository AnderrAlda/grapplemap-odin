### Changed
- `/orchestrate` drives its workers through Rex (one `w-<slug>` session per worker) instead of Herdr's `hc` (#266).

### Added
- `./build.sh worker-state <w-name>` and `worker-wait <w-name> [--for DUR]`: a worker's program status and an event-driven wait for it (#266).

### Removed
- `./build.sh space-id` and the `hc` permission rules (#266).
