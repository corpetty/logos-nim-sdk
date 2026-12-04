## The provider lifecycle state behind logos_module_set_call_caller and the teardown
## pair (logos-protocol 0.9.0's logos_module_impl.h), exercised without a host.

import std/[unittest]
import "../src/logos_sdk/lifecycle"

suite "who called this dispatch (set_call_caller)":
  test "outside a dispatch the caller is unknown":
    check currentCallerJson() == """{"kind":"unknown"}"""
    check currentCaller() == ("unknown", "")

  test "a push names the caller; a pop restores the outer one":
    pushCaller("""{"kind":"module","name":"chat_module"}""")
    check currentCaller() == ("module", "chat_module")
    pushCaller("""{"kind":"host"}""")           # a nested inbound call inside an outbound one
    check currentCaller() == ("host", "")
    popCaller()
    check currentCaller() == ("module", "chat_module")
    popCaller()
    check currentCaller() == ("unknown", "")

  test "a pop with nothing pushed is a no-op":
    popCaller(); popCaller()
    check currentCaller() == ("unknown", "")

  test "the protocol's reading rules: unknown kinds, missing fields, bad documents":
    for doc in ["""{"kind":"wizard","name":"x"}""", """{"name":"x"}""", """{"kind":"module"}""",
                """{"kind":7}""", "not json", ""]:
      pushCaller(doc)
      check currentCaller().kind == "unknown"
      popCaller()
    pushCaller("""{"kind":"module","name":"chat_module","instance":7}""")   # a bad instance is dropped
    check currentCaller() == ("module", "chat_module")
    popCaller()

suite "teardown (set_unload_done_callback / about_to_unload)":
  test "with no hook the module is quiescent":
    check aboutToUnload() == 0

  test "a hook with work answers 1, and unloadDone fires the host's callback once":
    var fired {.global.} = 0
    proc done(ud: pointer) {.cdecl, gcsafe.} = {.cast(gcsafe).}: inc fired
    setUnloadDoneCallback(done, nil)
    onAboutToUnload(proc (): bool = true)
    check aboutToUnload() == 1
    unloadDone()
    check fired == 1
    onAboutToUnload(proc (): bool = false)
    check aboutToUnload() == 0
