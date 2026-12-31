package onedrive

import "context"

func (f *Fs) FloppyOwner(ctx context.Context) (string, error) {
	switch f.driveType {
	case "personal":
		return "Personal", nil
	case "business", "documentLibrary":
		return "Work", nil
	}
	return "Unknown", nil
}
