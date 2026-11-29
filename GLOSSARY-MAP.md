# Glossary Map

Each top-level directory here is a stow package. A package gets its own glossary only when it
has vocabulary of its own worth pinning down.

## Contexts

- [Quickshell shell](./quickshell/GLOSSARY.md): the bar, launcher and overlays on Hyprland

## Relationships

- **Hyprland → Quickshell shell**: Hyprland submaps open quickshell overlays (the window picker)
  through `qs ipc`; the launcher's actions call back into Hyprland through `hyprctl dispatch`.
