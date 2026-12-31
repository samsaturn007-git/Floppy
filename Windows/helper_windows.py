"""Adapt the shared archive and VFS in the disposable Windows build tree."""
import sys
from pathlib import Path

src = Path(sys.argv[1])


def change(s, before, after):
    if s.count(before) != 1:
        raise ValueError(f"Shared helper changed near {before}")
    return s.replace(before, after)


def section(s, start, end, body):
    return s[:s.index(start)] + body + s[s.index(end, s.index(start)):]


# Win32 reports synthetic Unix permissions. Use the per-user LocalAppData ACL,
# authenticated session contents and non-following handles for state and input.
for name, var, path, label in [
    ("cmd/floppyarchive/command.go", "file", "args[2]", "source"),
    ("lib/floppyarchive/session.go", "f", "u.State", "session"),
]:
    file = src / name
    s = change(file.read_text(), '"syscall"', '"golang.org/x/sys/windows"')
    s = change(s, f"fd, err := syscall.Open({path}, syscall.O_RDONLY|syscall.O_NOFOLLOW|syscall.O_NONBLOCK, 0)",
               f"{var}, err := openRegular({path})")
    s = change(s, f'{var} := os.NewFile(uintptr(fd), "{label}")', '')
    if label == "session":
        s = change(s, "st.Mode().Perm()&0077 != 0 || ", "")
        s = section(s, "if err = os.Rename(temp.Name(), u.State)", "if u.Progress != nil", """
        old, err := windows.UTF16PtrFromString(temp.Name())
        if err != nil { return err }
        next, err := windows.UTF16PtrFromString(u.State)
        if err != nil { return err }
        if err = windows.MoveFileEx(old, next, windows.MOVEFILE_REPLACE_EXISTING|windows.MOVEFILE_WRITE_THROUGH); err != nil { return err }
        """)
    file.write_text(s + """
func openRegular(path string) (*os.File, error) {
    p, err := windows.UTF16PtrFromString(path)
    if err != nil { return nil, err }
    h, err := windows.CreateFile(p, windows.GENERIC_READ, windows.FILE_SHARE_READ,
        nil, windows.OPEN_EXISTING, windows.FILE_FLAG_OPEN_REPARSE_POINT, 0)
    if err != nil { return nil, err }
    var st windows.ByHandleFileInformation
    err = windows.GetFileInformationByHandle(h, &st)
    if err != nil || st.NumberOfLinks != 1 || st.FileAttributes & (windows.FILE_ATTRIBUTE_REPARSE_POINT|windows.FILE_ATTRIBUTE_DIRECTORY|windows.FILE_ATTRIBUTE_OFFLINE) != 0 {
        windows.CloseHandle(h)
        return nil, invalid
    }
    return os.NewFile(uintptr(h), path), nil
}
""")

file = src / "fs/fshttp/floppy.go"
s = file.read_text()
for var in ("dir", "st"):
    s = change(s, var + ".Mode().Perm()&0077 != 0 || ", "")
file.write_text(s)
file = src / "vfs/vfscache/floppy.go"
s = change(file.read_text(), '"syscall"', '"golang.org/x/sys/windows"')
s = change(s, "|syscall.O_NOFOLLOW", "")
s = change(s, "syscall.Flock(int(lock.Fd()), syscall.LOCK_EX|syscall.LOCK_NB)",
           "windows.LockFileEx(windows.Handle(lock.Fd()), windows.LOCKFILE_EXCLUSIVE_LOCK|windows.LOCKFILE_FAIL_IMMEDIATELY, 0, 1, 0, &windows.Overlapped{})")
s = change(s, "syscall.EWOULDBLOCK", "windows.ERROR_LOCK_VIOLATION")
s = change(s, " || stat.Mode().Perm()&0077 != 0", "")
s = section(s, "func floppySyncDirectory", "// FloppyRelease", """
func floppyStage(file *os.File) error { return file.Sync() }
func floppyRename(before, after string) error {
    old, err := windows.UTF16PtrFromString(before)
    if err != nil { return err }
    next, err := windows.UTF16PtrFromString(after)
    if err != nil { return err }
    return windows.MoveFileEx(old, next, windows.MOVEFILE_REPLACE_EXISTING|windows.MOVEFILE_WRITE_THROUGH)
}

""")
s = change(s, "os.Rename(record.Name(),", "floppyRename(record.Name(),")
s = change(s, "return floppySyncDirectory(folder)", "return nil")
s = section(s, "var stat syscall.Statfs_t", "if bytes < 0", """
    path, err := windows.UTF16PtrFromString(dir)
    if err != nil { return err }
    var free uint64
    if err := windows.GetDiskFreeSpaceEx(path, &free, nil, nil); err != nil { return err }
    """)
file.write_text(change(s, "syscall.ENOSPC", "windows.ERROR_DISK_FULL"))
file = src / "vfs/vfscache/item.go"
s = change(file.read_text(), "os.Rename(out.Name(), osPathMeta)", "floppyRename(out.Name(), osPathMeta)")
s = change(s, "checkErr(floppySyncDirectory(filepath.Dir(item.fd.Name())))", "// Windows flushes the handle and publishes metadata with MOVEFILE_WRITE_THROUGH.")
file.write_text(change(s, "return floppyCommit(osPathMeta)", "return nil"))
