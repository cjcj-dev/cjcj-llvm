; RUN: llc -opaque-pointers --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu %s -o - | FileCheck %s

declare token @llvm.cj.gc.statepoint(...)
declare i32 @llvm.cj.gc.result.i32(token)

; The SysV vararg call must report the double in %xmm0 to its callee.
define i32 @indirect_vararg(ptr %callee, double %arg) gc "cangjie" {
; CHECK-LABEL: indirect_vararg:
; CHECK: movb $1, %al
; CHECK: callq *
  %sp = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, ptr elementtype(i32 (i32, ...)) %callee, i32 2, i32 0, i32 0, double %arg)
  %result = call i32 @llvm.cj.gc.result.i32(token %sp)
  ret i32 %result
}
