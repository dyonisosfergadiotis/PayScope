# PayScope: Arbeitsregeln

## Release Notes bei jedem Push

Jeder Push, der zu einer App-Version gehört, braucht Release Notes. Das gilt immer, ohne dass es im Auftrag steht.

1. **Datei:** `Release Notes <Version>.txt` im Projektordner, Version = `MARKETING_VERSION` des Targets PayScope. Vor dem Push anlegen oder ergänzen und mitcommitten.
2. **Inhalt:** kurz, auf Deutsch, für Nutzer geschrieben, mit drei Abschnitten:
   - `ÄNDERUNGEN`: Neues und Verbessertes
   - `BEHOBEN`: behobene Fehler
   - `BEKANNTE FEHLER`: was zurzeit nicht stimmt oder noch ungetestet ist. Nur Belegtes eintragen, nichts erfinden. Ist nichts bekannt, steht dort „Keine bekannt“. Behobenes wandert nach `BEHOBEN`.
3. **GitHub-Release:** nach dem Push mit dem Text der Datei veröffentlichen, damit er unter „Releases“ sichtbar ist.
   - Arbeitsbranch: Vorabversion `v<Version>-beta.<N>`, bei jedem Push mit App-Änderungen die nächste Nummer:
     `gh release create v<Version>-beta.<N> --target <Commit> --prerelease --title "PayScope <Version> Beta <N>" --notes-file "Release Notes <Version>.txt"`
   - Auf `main`: endgültiges Release `v<Version>` ohne `--prerelease`.
   - Ändert ein Push nur Texte, das neueste Release der Version mit `gh release edit <Tag> --notes-file …` aktualisieren. Vorhandene Tags nicht verschieben oder löschen.

Die Regel erlaubt keinen Push von sich aus: Gepusht wird nur auf Auftrag. Release Notes und Release gehören dann dazu.
