; RUN: llc -mtriple=aarch64-unknown-linux-gnu --cangjie-pipeline -O2 -opaque-pointers < %s | FileCheck %s

; Late AArch64 SimplifyCFG must preserve both direct wrapped callees after
; statepoint rewriting. These opaque-pointer operands have no elementtype.

declare i32 @__cj_personality_v0(...)
declare fastcc void @cold_raise_first() cold noreturn
declare fastcc void @cold_raise_second() cold noreturn
declare token @llvm.cj.gc.statepoint(...)
declare void @cleanup()

define void @handle_error(i1 %cond) gc "cangjie" personality ptr @__cj_personality_v0 {
; CHECK-LABEL: handle_error:
; CHECK-DAG: bl cold_raise_first
; CHECK-DAG: bl cold_raise_second
entry:
  br i1 %cond, label %cold.raise.first, label %cold.raise.second
cold.raise.first:
  %sp1 = invoke fastcc token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, ptr @cold_raise_first, i32 0, i32 0)
          to label %first.cont unwind label %lpad
cold.raise.second:
  %sp2 = invoke fastcc token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, ptr @cold_raise_second, i32 0, i32 0)
          to label %second.cont unwind label %lpad
first.cont:
  unreachable
second.cont:
  unreachable
lpad:
  %ex = landingpad { ptr, i32 } cleanup
  call void @cleanup()
  resume { ptr, i32 } %ex
}
