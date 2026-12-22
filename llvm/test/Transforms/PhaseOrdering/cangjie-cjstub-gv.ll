; RUN: opt -S -passes=ipsccp < %s | FileCheck %s
; RUN: opt -S -passes=constmerge < %s | FileCheck %s
; RUN: opt -S -passes=globalopt < %s | FileCheck %s
; RUN: opt -S -passes=globaldce < %s | FileCheck %s
; RUN: opt -S -passes='default<O2>' < %s | FileCheck %s

; The AsmPrinter looks up <callee>.CJStubGV by name when it emits a call through
; CJ_MCC_N2CStub or CJ_MCC_C2NStub. The global has no IR user until then, and
; deleting it turns the stub call into a direct call.

; CHECK-DAG: @managed.CJStubGV = internal {{.*}}ptr @managed
; CHECK-DAG: @native.CJStubGV = internal {{.*}}ptr @native

@managed.CJStubGV = internal global ptr @managed #0
@native.CJStubGV = internal global ptr @native #0

declare i64 @managed(i64) "c2cj"
declare i64 @native(i64) "cj2c"

define i64 @wrapper(i64 %x) "cjstub" {
  %r = tail call i64 @managed(i64 %x)
  ret i64 %r
}

define i64 @caller(i64 %x) {
  %r = call i64 @native(i64 %x)
  ret i64 %r
}

attributes #0 = { "cj-native" }
