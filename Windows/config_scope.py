"""Keep the upstream config format compatible with earlier desktop versions."""
import sys
from pathlib import Path
path = Path(sys.argv[1]) / "fs/config/configfile/configfile.go"
data = path.read_text()
for before, after in (
    ("func (s *Storage) _check() {", """func (s *Storage) _check() {
    if os.Getenv("FLOPPY_SCOPE") != "" && s.gc != nil {return}"""),
    ("s.gc = gc\n\n\treturn nil", """s.gc, err = selectAccount(gc,os.Getenv("FLOPPY_SCOPE"))
    return err"""),
    ("configDir, configName := filepath.Split(configPath)", """if id:=os.Getenv("FLOPPY_SCOPE");id!="" {
        return saveAccount(configPath,id,s.gc)
    }
    configDir, configName := filepath.Split(configPath)"""),
):
    if data.count(before) != 1:
        raise ValueError("Review changed helper storage code before patching")
    data = data.replace(before, after)
path.write_text(data)
