{{/* CEL: AuthorizationPolicy rule r names its callers in every source. */}}
{{- define "kyverno-policy.ruleNamesCallers" -}}
r.?from.orValue([]).size() > 0 && r.from.all(f,
[f.?source.?principals.orValue([]), f.?source.?namespaces.orValue([])].exists(c, c.size() > 0 && !('*' in c)))
{{- end }}

{{/* A PolicyException skips every validation, so it must also enforce the pod port rule. */}}
{{- define "kyverno-policy.podPorts" -}}
object.?spec.?rules.orValue([]).all(r, !has(r.when) &&
r.?from.orValue([]).all(f, f.source.all(k, k == 'principals')) &&
r.?to.orValue([]).size() > 0 && r.to.all(t,
t.?operation.?ports.orValue([]).size() > 0 && t.operation.all(k, k == 'ports')))
{{- end }}

{{- define "kyverno-policy.workloadAccount" -}}
(object.kind == 'Pod' ? object.spec :
  object.kind == 'CronJob' ? object.spec.jobTemplate.spec.template.spec :
  object.spec.template.spec).?serviceAccountName.orValue('')
{{- end -}}
