## Provider lifecycle state the generated `logos_module_*` exports delegate to: who
## called the running dispatch (protocol 0.6) and teardown (protocol 0.5). Pure, no
## `lp_*`, so it is unit-tested headlessly (tests/tlifecycle.nim); `api` re-exports it.

import std/[json, locks]

# ── provider side: who called this dispatch (protocol 0.6) ──────────────────────
# The host wraps each dispatch in one push/pop pair on the dispatching thread, through
# `logos_module_set_call_caller`; a nested inbound call can arrive inside a handler's
# outbound call, so it is a per-thread STACK. The document is logos-protocol's
# (cpp/logos_module_impl.h): {"kind":"module","name":…}, {"kind":"host"}, …

var gCallers {.threadvar.}: seq[string]

proc pushCaller*(callerJson: string) = gCallers.add callerJson
proc popCaller*() =
  ## A pop with nothing pushed is a no-op, as the protocol requires.
  if gCallers.len > 0: gCallers.setLen(gCallers.len - 1)

proc currentCallerJson*(): string =
  ## The innermost caller of the dispatch running on this thread, as the host sent it;
  ## {"kind":"unknown"} outside a dispatch (a worker, a timer, an emit).
  if gCallers.len > 0: gCallers[^1] else: """{"kind":"unknown"}"""

proc currentCaller*(): tuple[kind, name: string] =
  ## The caller's kind and, for a module, its name. Read by the protocol's rules: no
  ## "kind", an unparseable document or an unknown kind is "unknown", and a module
  ## without a name is "unknown" too.
  var j: JsonNode
  try: j = parseJson(currentCallerJson())
  except CatchableError: return ("unknown", "")
  if j.kind != JObject or j{"kind"}.isNil or j["kind"].kind != JString: return ("unknown", "")
  case j["kind"].getStr()
  of "host": ("host", "")
  of "module", "operator":
    let n = j{"name"}
    if n.isNil or n.kind != JString or n.getStr().len == 0: ("unknown", "")
    else: (j["kind"].getStr(), n.getStr())
  of "derived":
    let p = j{"parent"}
    if p.isNil or p.kind != JString or j{"leaf"}.isNil: ("unknown", "") else: ("derived", p.getStr())
  else: ("unknown", "")

# ── provider side: teardown (protocol 0.5) ───────────────────────────────────
# Before unloading, the host installs a done-callback and asks whether the module is
# quiescent: 0 = done now, 1 = it will call the callback exactly once when done. The
# host's wait is bounded. A module with work to finish registers a hook that starts it
# and answers true, then calls `unloadDone()` when it is finished.

type UnloadDoneCb* = proc (userData: pointer) {.cdecl, gcsafe.}
type AboutToUnloadHook* = proc (): bool {.gcsafe.}

var gUnloadLock: Lock
var gUnloadCb: UnloadDoneCb
var gUnloadUd: pointer
var gUnloadHook: AboutToUnloadHook
initLock(gUnloadLock)

proc setUnloadDoneCallback*(cb: UnloadDoneCb, userData: pointer) =
  withLock gUnloadLock:
    gUnloadCb = cb
    gUnloadUd = userData

proc onAboutToUnload*(hook: AboutToUnloadHook) =
  ## Register what to do when the host asks to unload: answer true when work remains
  ## (then call `unloadDone()` once it is finished), false when there is none.
  withLock gUnloadLock: gUnloadHook = hook

proc unloadDone*() =
  ## Tell the host the work `onAboutToUnload` started is finished.
  var cb: UnloadDoneCb
  var ud: pointer
  withLock gUnloadLock:
    cb = gUnloadCb
    ud = gUnloadUd
  if cb != nil: cb(ud)

proc aboutToUnload*(): cint =
  ## 0 when quiescent (no hook, or the hook has nothing left), 1 when the hook started
  ## work it will finish with `unloadDone()`.
  var hook: AboutToUnloadHook
  withLock gUnloadLock: hook = gUnloadHook
  if hook == nil: return 0
  let pending = (try: hook() except CatchableError: false)
  if pending: 1 else: 0
