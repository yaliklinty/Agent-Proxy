Legacy .cmd entries (all 8 targets), replaced as primary entries by the .exe launchers in the parent folder.
Windows cannot give a .cmd file its own icon, so each primary entry is a small compiled .exe
that carries the brand icon and forwards to the matching launch-*.ps1 wrapper.
These .cmd files check both their own folder and the parent folder for launch-*.ps1, so they
work both here in _cmd-legacy\ and if copied to the parent folder.
