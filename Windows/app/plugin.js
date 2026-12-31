const fs = require('fs'),
  p = require('path'),
  { ordinary, free, child, check } = require('./files')
async function plugin(folder, dir, portable, ps) {
  const dest = free(p.join(ordinary(folder), 'Floppy Local Plugin'))
  check(
    !/(?:^|[\\/])(OneDrive|Dropbox|pCloud(?: Drive| Sync)?|Drime(?: Drive| Sync)?|iCloud Drive|Google Drive)/i.test(
      folder
    ),
    'Choose a folder outside synced storage.'
  )
  const exe = p.join(dir, 'floppy-agent.exe')
  check(fs.existsSync(exe), 'Use the packaged Windows application.')
  const plugin = portable ? '' : 'plugins/floppy/'
  const root = portable
    ? fs.mkdtempSync(p.join(fs.realpathSync.native(require('os').tmpdir()), 'Floppy-plugin-'))
    : dest
  if (!portable) fs.mkdirSync(root)
  const json = (file, value) =>
    fs.writeFileSync(child(root, file), JSON.stringify(value, null, 2), { flag: 'wx' })
  try {
    json(plugin + '.codex-plugin/plugin.json', {
      name: 'floppy',
      version: require('../package.json').version,
      mcpServers: './.mcp.json',
      description: 'Review file details and propose moves. Approve each change in Floppy.',
    })
    json(plugin + '.mcp.json', {
      mcpServers: {
        floppy: {
          command: portable ? '$' + '{PLUGIN_ROOT}/floppy-agent.exe' : exe,
          args: ['--desktop-plugin'],
        },
      },
    })
    if (portable) {
      // Include only the helper and its runtime, never the user's database or keys.
      for (const name of [
        'Floppy.exe',
        'floppy-agent.exe',
        'LICENSE',
        'LICENSES.chromium.html',
        'chrome_100_percent.pak',
        'chrome_200_percent.pak',
        'd3dcompiler_47.dll',
        'dxcompiler.dll',
        'electron_wer.dll',
        'ffmpeg.dll',
        'icudtl.dat',
        'resources.pak',
        'snapshot_blob.bin',
        'v8_context_snapshot.bin',
        'vk_swiftshader.dll',
        'vk_swiftshader_icd.json',
        'vulkan-1.dll',
        'locales/en-US.pak',
      ]) {
        const source = p.join(dir, name)
        check(fs.lstatSync(source).isFile())
        fs.copyFileSync(source, child(root, name))
      }
      json('resources/app/package.json', {
        name: 'floppy-agent',
        version: require('../package.json').version,
      })
      for (const name of [
        'agent.js',
        'files.js',
        'state.js',
        'scope.js',
        'native.js',
        'space-plan.js',
        'assets/koffi/index.js',
        'assets/koffi/indirect.js',
        'assets/koffi/LICENSE.txt',
        'assets/koffi/package.json',
        'assets/koffi/build/koffi/win32_x64/koffi.node',
      ])
        fs.copyFileSync(p.join(__dirname, name), child(root, 'resources/app/app/' + name))
      const output = free(dest + '.zip')
      await ps('zip', { path: root, output })
      return output
    }
    json('.agents/plugins/marketplace.json', {
      name: 'floppy-local',
      plugins: [
        {
          name: 'floppy',
          source: { source: 'local', path: './plugins/floppy' },
          policy: { installation: 'AVAILABLE', authentication: 'ON_INSTALL' },
          category: 'Productivity',
        },
      ],
    })
    const guide = p.join(dest, 'Setup.txt')
    fs.writeFileSync(
      guide,
      'Keep this folder on this computer. Export again if you move Floppy.\r\nOpen a terminal in this folder and run\r\n\r\ncodex plugin marketplace add .\r\ncodex plugin add floppy@floppy-local\r\n\r\nOnly approve sessions you initiated. Review changes in Floppy under Agents.\r\n',
      { flag: 'wx' }
    )
    return guide
  } finally {
    if (portable) fs.rmSync(root, { recursive: true, force: true })
  }
}
module.exports = plugin
