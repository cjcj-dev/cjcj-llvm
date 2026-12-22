; RUN: not --crash llc -mtriple=aarch64-linux-gnu -mattr=+sve < %s -o /dev/null 2>&1 | FileCheck %s

; The first spill fits in the hole of the callee-save area. The scalable object
; lies between x29 and the second, so no fixed x29 offset reaches that one.
; Report it instead of recording an sp offset.
; CHECK: LLVM ERROR: Cangjie stackmap slot is not addressable from x29

declare void @callee()
declare token @llvm.experimental.gc.statepoint.p0(i64, i32, ptr, i32, i32, ...)
declare ptr addrspace(1) @llvm.experimental.gc.relocate.p1(token, i32, i32)

define ptr addrspace(1) @sve(ptr addrspace(1) %a, ptr addrspace(1) %b) gc "cangjie" {
  %v = alloca <vscale x 4 x i32>, align 16
  store volatile <vscale x 4 x i32> zeroinitializer, ptr %v
  %t = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void ()) @callee, i32 0, i32 0, i32 0, i32 0) ["gc-live"(ptr addrspace(1) %a, ptr addrspace(1) %b)]
  %r = call ptr addrspace(1) @llvm.experimental.gc.relocate.p1(token %t, i32 0, i32 0)
  %s = call ptr addrspace(1) @llvm.experimental.gc.relocate.p1(token %t, i32 1, i32 1)
  store volatile ptr addrspace(1) %s, ptr %v
  ret ptr addrspace(1) %r
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}
