local defaultProject = 'default';
local defaultRevision = 'HEAD';

local ArgoCDApplication(config={}, revision=defaultRevision) = {
  apiVersion: 'argoproj.io/v1alpha1',
  kind: 'Application',
  metadata: {
    name: config.name,
    namespace: 'argocd',
    finalizers: [
      'resources-finalizer.argocd.argoproj.io',
    ],
    annotations+: std.mergePatch(
      (if 'wave' in config then {
        'argocd.argoproj.io/sync-wave': config.wave,
      } else {}),
      (if 'serverSideDiff' in config then {
        'argocd.argoproj.io/compare-options': 'ServerSideDiff=' + config.serverSideDiff,
      } else {})
    ),
  },
  spec: {
    project: defaultProject,
    source: if 'source' in config then config.source else {
      repoURL: 'https://github.com/siutsin/otaru.git',
      path: std.get(config, 'path', 'helm-charts/' + config.name),
      targetRevision: revision,
      [if 'helm' in config then 'helm']: config.helm,
      [if 'plugin' in config then 'plugin']: config.plugin,
    },
    destination: {
      server: 'https://kubernetes.default.svc',
      namespace: std.get(config, 'namespace', 'argocd'),
    },
    syncPolicy: {
      automated: {
        prune: true,
        selfHeal: true,
      } + std.get(config, 'automated', {}),
      syncOptions: [
        'ServerSideApply=true',
        'CreateNamespace=true',
      ] + (if 'ignoreDiff' in config then ['RespectIgnoreDifferences=true'] else []) + std.get(config, 'syncOptions', []),
    },
    ignoreDifferences: [
      {
        group: 'apiextensions.k8s.io',
        kind: 'CustomResourceDefinition',
        jsonPointers: [
          '/spec/preserveUnknownFields',
        ],
      },
    ] + (if 'ignoreDiff' in config then config.ignoreDiff else []),
  },
};
{
  new:: ArgoCDApplication,
}
