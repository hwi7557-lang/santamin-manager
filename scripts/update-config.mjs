const [repo, pubkey] = process.argv.slice(2)
console.log(JSON.stringify({ bundle: { createUpdaterArtifacts: true }, plugins: { updater: { pubkey: pubkey.trim(), endpoints: [`https://github.com/${repo}/releases/latest/download/latest.json`], windows: { installMode: 'passive' } } } }))
