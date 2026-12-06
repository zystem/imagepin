import std/[os, strutils, times, uri]
import promlite
import imagepin/[httpx, kube, pinner, imageref, log]

const
  SaDir = "/var/run/secrets/kubernetes.io/serviceaccount"

proc envInt(name: string; default: int): int =
  let v = getEnv(name, $default)
  try:
    parseInt(v)
  except ValueError:
    stderr.writeLine(name & " must be a whole number, got '" & v & "'")
    quit(2)

proc envBool(name: string): bool =
  getEnv(name, "").toLowerAscii in ["1", "true", "yes"]

proc csv(name: string): seq[string] =
  for p in getEnv(name, "").split(','):
    if p.strip().len > 0:
      result.add p.strip()

proc hostOf(url: string): string =
  let u = parseUri(url)
  if u.port.len > 0: u.hostname & ":" & u.port else: u.hostname

var
  cfg: Config
  state: PinnerState
  kubeReq, harborReq: Requester

proc collect(m: var MetricsBuilder) {.gcsafe.} =
  {.cast(gcsafe).}:
    let started = epochTime()
    logInfo("cycle start")
    var stats = runCycle(cfg, kubeReq, harborReq, state, started)
    finishCycle(state, stats, epochTime())
    logInfo("cycle done: in use=" & $stats.imagesInUse & " pinned=" & $stats.pinned &
      " created=" & $stats.created & " missing=" & $stats.missing.len &
      " failed=" & $stats.failed & " stale=" & $stats.stalePins &
      " removed=" & $stats.removed & " in " & $state.last.durationSeconds & "s")
    emitMetrics(m, cfg, state)

proc main() =
  cfg.cluster = getEnv("CLUSTER_NAME")
  if not isValidClusterName(cfg.cluster):
    stderr.writeLine("CLUSTER_NAME is required: lower case letters, digits, '.' and '-', " &
      "40 characters at most")
    quit(2)
  cfg.harborApi = getEnv("HARBOR_API_URL").strip(chars = {'/'})
  if cfg.harborApi.len == 0:
    stderr.writeLine("HARBOR_API_URL env variable is required.")
    quit(2)
  cfg.harborHosts = csv("HARBOR_REGISTRY_HOSTS")
  if cfg.harborHosts.len == 0:
    cfg.harborHosts = @[hostOf(cfg.harborApi)]
  try:
    cfg.sources = parseSources(getEnv("SOURCES", "all"))
  except ValueError as e:
    stderr.writeLine("SOURCES: " & e.msg)
    quit(2)
  cfg.dryRun = envBool("DRY_RUN")
  cfg.unpinAfterSeconds = envInt("UNPIN_AFTER_SECONDS", 604800)
  cfg.sweepIntervalSeconds = envInt("SWEEP_INTERVAL_SECONDS", 3600)
  cfg.sweepProjects = csv("SWEEP_PROJECTS")

  let host = getEnv("KUBERNETES_SERVICE_HOST")
  cfg.kubeApi = getEnv("KUBE_API_URL").strip(chars = {'/'})   # for development
  if cfg.kubeApi.len == 0:
    if host.len == 0:
      stderr.writeLine("KUBERNETES_SERVICE_HOST is not set: imagepin runs inside a cluster.")
      quit(2)
    let port = getEnv("KUBERNETES_SERVICE_PORT", "443")
    cfg.kubeApi = "https://" & (if ':' in host: "[" & host & "]" else: host) & ":" & port
  let timeoutMs = envInt("HTTP_TIMEOUT_SECONDS", 30) * 1000
  let dev = existsEnv("KUBE_API_URL")
  try:
    kubeReq = newKubeRequester(
      getEnv("KUBE_TOKEN_FILE", if dev: "" else: SaDir / "token"),
      getEnv("KUBE_CA_FILE", if dev: "" else: SaDir / "ca.crt"), timeoutMs)
    harborReq = newHarborRequester(getEnv("HARBOR_USERNAME"), getEnv("HARBOR_PASSWORD"),
      getEnv("HARBOR_CA_FILE"), timeoutMs)
  except CatchableError as e:
    stderr.writeLine("cannot set up TLS (check KUBE_CA_FILE and HARBOR_CA_FILE): " & e.msg)
    quit(2)

  let exporterPort = envInt("EXPORTER_PORT", 9090)
  let bindAddress = getEnv("BIND_ADDRESS", "0.0.0.0")
  logInfo("cluster=" & cfg.cluster & " harbor=" & cfg.harborApi & " hosts=" &
    cfg.harborHosts.join(",") & " dry_run=" & $cfg.dryRun & " unpin_after=" &
    $cfg.unpinAfterSeconds & "s")
  let exporter = newExporter(
    address = bindAddress,
    port = exporterPort,
    refreshIntervalSeconds = envInt("REFRESH_INTERVAL_SECONDS", 300),
    collector = collect,
    dataDir = getEnv("PROM_LITE_DATA_DIR", "/data"),
    metricsFileName = "metrics")
  exporter.run()

when isMainModule:
  main()
