; REQUIRES: x86-registered-target, aarch64-registered-target
; RUN: llc -O2 -cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -stop-after=cangjie-stack-pointer-inserter %s -o - | FileCheck %s
; RUN: llc -O2 -cangjie-pipeline -mtriple=aarch64-unknown-linux-gnu -stop-after=cangjie-stack-pointer-inserter %s -o - | FileCheck %s
; RUN: llc -O2 -cangjie-pipeline -mtriple=aarch64-apple-macosx11 -stop-after=cangjie-stack-pointer-inserter %s -o - | FileCheck %s
; RUN: llc -O2 -cangjie-pipeline -mtriple=x86_64-pc-windows-msvc -stop-after=cangjie-stack-pointer-inserter %s -o - | FileCheck %s

declare token @llvm.cj.gc.statepoint(...)
declare void @callee()

; The backend copies the incoming pointer to a callee-saved register.
; On AAPCS64 the leading scalar also forces the i128 to an even GPR pair.
; CHECK-LABEL: name: wide
; CHECK: STATEPOINT 0,{{.*}} 2, 1, ${{rbx|rsi|x19}}, csr
define i8* @wide(i64 %n, i128 %wide, i8* %p) gc "cangjie" {
  %tok = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void ()* @callee, i32 0, i32 0)
  ret i8* %p
}

; CHECK-LABEL: name: empty
; CHECK: STATEPOINT 0,{{.*}} 2, 1, ${{rbx|rsi|x19}}, csr
define i8* @empty({} %empty, i8* %p) gc "cangjie" {
  %tok = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void ()* @callee, i32 0, i32 0)
  ret i8* %p
}

; The ninth argument is on the stack on both targets.
; CHECK-LABEL: name: stacked
; CHECK: STATEPOINT 0,{{.*}} 2, 1, {{(1, 8, %fixed-stack\.[0-9]+, 0|\$(rbx|rsi|x19))}}, csr
define i8* @stacked(i64 %a, i64 %b, i64 %c, i64 %d, i64 %e, i64 %f, i64 %g, i64 %h, i8* %p) gc "cangjie" {
  %tok = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void ()* @callee, i32 0, i32 0)
  ret i8* %p
}
