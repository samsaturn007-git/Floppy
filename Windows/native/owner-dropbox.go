package dropbox

import "context"

func (f *Fs) FloppyOwner(ctx context.Context) (string, error) {
	user, err := f.users.GetCurrentAccountContext(ctx)
	if err != nil {
		return "", err
	}
	if user.Team != nil {
		return "Work", nil
	}
	return "Unknown", nil
}
