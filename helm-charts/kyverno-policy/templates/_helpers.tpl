{{/* CEL: AuthorizationPolicy rule r names its callers in every source. */}}
{{- define "kyverno-policy.ruleNamesCallers" -}}
r.?from.orValue([]).size() > 0 && r.from.all(f,
[f.?source.?principals.orValue([]), f.?source.?namespaces.orValue([])].exists(c, c.size() > 0 && !('*' in c)))
{{- end }}
