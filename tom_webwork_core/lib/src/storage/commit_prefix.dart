/// What Webwork puts before the commit messages a storage backend writes for
/// it (`webwork: save notes.webwork`), so a repository's history says which
/// application made a commit. Every composition root that builds a GitHub
/// backend passes it, which is why it is one constant.
const webworkCommitMessagePrefix = 'webwork: ';
