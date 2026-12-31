package drive

import "context"

func (f *Fs) FloppyOwner(ctx context.Context) (string, error) {
	if f.opt.TeamDriveID != "" {
		return "Work", nil
	}
	return "Unknown", nil
}
