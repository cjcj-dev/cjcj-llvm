; RUN: llc -mtriple=x86_64-unknown-linux-gnu -O2 -max-registers-for-gc-values=4 -filetype=obj < %s | llvm-readobj --stackmap - | FileCheck %s

; ID 5 must spill both the base and derived locations just like ID 0 when
; the function does not use Cangjie GC.
; CHECK: Record ID: 0,
; CHECK:      #4: Indirect [R#7 + 8]
; CHECK-NEXT: #5: Indirect [R#7 + 8]
; CHECK: Record ID: 5,
; CHECK:      #4: Indirect [R#7 + 8]
; CHECK-NEXT: #5: Indirect [R#7 + 8]

declare void @callee()
declare token @llvm.experimental.gc.statepoint.p0(i64, i32, ptr, i32, i32, ...)
declare ptr addrspace(1) @llvm.experimental.gc.relocate.p1(token, i32, i32)

define ptr addrspace(1) @id0(ptr addrspace(1) %p) gc "statepoint-example" {
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(
      i64 0, i32 0, ptr elementtype(void ()) @callee, i32 0, i32 0, i32 0, i32 0) ["gc-live"(ptr addrspace(1) %p)]
  %r = call ptr addrspace(1) @llvm.experimental.gc.relocate.p1(token %sp, i32 0, i32 0)
  ret ptr addrspace(1) %r
}

define ptr addrspace(1) @id5(ptr addrspace(1) %p) gc "statepoint-example" {
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(
      i64 5, i32 0, ptr elementtype(void ()) @callee, i32 0, i32 0, i32 0, i32 0) ["gc-live"(ptr addrspace(1) %p)]
  %r = call ptr addrspace(1) @llvm.experimental.gc.relocate.p1(token %sp, i32 0, i32 0)
  ret ptr addrspace(1) %r
}
