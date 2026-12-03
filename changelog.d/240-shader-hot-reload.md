### Added
- Debug builds reload the modern renderer's shaders when a file under `src/render/shaders/` changes (checked every 0.5 s); a shader that does not compile keeps the previous one and prints the error. Release builds contain none of it (#240).
