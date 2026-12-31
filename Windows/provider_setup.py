"""Install the two extra backend bridges only in the private Windows helper."""
from pathlib import Path
import shutil
import sys

src = Path(sys.argv[1])
here = Path(__file__).parent


def patch(path, before, after):
    file = src / path
    text = file.read_text()
    if text.count(before) != 1:
        raise RuntimeError(f"Expected one insertion point for {before} in {path}")
    file.write_text(text.replace(before, after))


for backend in ("pcloud", "drime"):
    shutil.copyfile(here / f"native/provider-{backend}.go",
                    src / f"backend/{backend}/floppy_provider.go")

# A combined mount can construct multiple regional accounts concurrently.
# Give each account its own token endpoint before initializing OAuth.
pcloud = "backend/pcloud/pcloud.go"
patch(pcloud, "if !hostnameRe.MatchString(hostname) {",
      'if !hostnameRe.MatchString(hostname) || !floppyRegion(hostname) {')
patch(pcloud, "updateTokenURL(oauthConfig, optc.Hostname)",
      "regional := *oauthConfig\n updateTokenURL(&regional, optc.Hostname)")
patch(pcloud, "OAuth2Config: oauthConfig,", "OAuth2Config: &regional,")
patch(pcloud, "oAuthClient, ts, err := oauthutil.NewClient(ctx, name, m, oauthConfig)",
      '''if !floppyRegion(opt.Hostname) { return nil, errors.New("unsupported pCloud region") }
      regional := *oauthConfig
      updateTokenURL(&regional, opt.Hostname)
      oAuthClient, ts, err := oauthutil.NewClient(ctx, name, m, &regional)''')
patch(pcloud, "updateTokenURL(oauthConfig, opt.Hostname)",
      "oAuthClient.Transport = floppyTransport{opt.Hostname, oAuthClient.Transport, fshttp.NewClient(ctx).Transport}")

drime = "backend/drime/drime.go"
patch(drime, '"github.com/rclone/rclone/fs/fshttp"', '')
patch(drime, 'NewFs:       NewFs,', 'NewFs: NewFs,\n Config: floppyConfig,')
patch(drime, 'Name: "access_token",',
      'Name:"client_id", Help:"Public desktop OAuth client ID", Advanced:true}, {Name:"access_token",')
patch(drime, 'client := fshttp.NewClient(ctx)',
      'client, err := floppyClient(ctx, name, m, opt.AccessToken); if err != nil { return nil, err }')
patch(drime, 'f.srv.SetHeader("Authorization", "Bearer "+f.opt.AccessToken)', '')
patch(drime, 'type Object struct {', 'type Object struct {\n floppyRevision string')
patch(drime, 'o.url = info.URL', '''o.url = info.URL
 o.floppyRevision = info.FileName
 if h,ok := info.FileHash.(string); ok && len(h)==64 {o.floppyRevision += ":"+h}
''')

session = "lib/floppyarchive/session.go"
shutil.copyfile(here / "native/provider-archive.go", src / "lib/floppyarchive/windows_providers.go")
shutil.copyfile(here / "tests/helper/providers_test.go", src / "lib/floppyarchive/windows_providers_test.go")
patch(session, 'Finalizing      bool', 'Finalizing bool\n Tags []string\n PartsDone bool\n Published bool')
patch(session, 'switch u.Kind {', '''switch u.Kind {
        case "pcloud": err=u.pcloud(ctx)
        case "drime": err=u.drime(ctx)''')
# All parts may already be durable while Drime's separate publication is pending.
patch(session, "if u.Offset == u.Size && !u.Finalizing {",
      'if u.Offset == u.Size && !u.Finalizing && !(u.Kind=="drime" && u.Session!="" && !u.Published) {')
patch(session, "u.Finalizing = false\n\t\treturn u.save(u.Size)",
      "u.Finalizing = false\n u.Published=true\n\t\treturn u.save(u.Size)")
patch(session, "if exists {\n\t\t\treturn u.save(u.Size)",
      "if exists {\n u.Published=true\n return u.save(u.Size)")
