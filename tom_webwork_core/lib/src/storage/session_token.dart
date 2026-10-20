/// The environment variable a desktop root reads a **session** GitHub token
/// from (woneqrb8). The token is held in memory for the process and never
/// written to the settings container — the same terms as the Anthropic key the
/// standalone AI transport inherits — and the transport scrubs it from the AI
/// server child's environment. One name here, in the default entry point, so
/// the root that reads it and the transport that scrubs it agree without
/// either naming the GitHub tier.
const webworkGitHubSessionTokenEnvVar = 'WEBWORK_GITHUB_TOKEN';
