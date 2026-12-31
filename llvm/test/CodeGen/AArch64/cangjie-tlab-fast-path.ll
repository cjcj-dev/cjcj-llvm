; RUN: llc -mtriple=aarch64-linux-gnu -verify-machineinstrs < %s | FileCheck %s
; RUN: llc -mtriple=arm64-apple-darwin -verify-machineinstrs < %s | FileCheck %s

; The TLAB top and end are adjacent, so one ldp loads both. The slow path keeps
; its call and return address. The instruction counts must match
; AArch64InstrInfo::getInstSizeInBytes.

; CHECK-LABEL: {{^_?}}new_object:
; CHECK:         ldr x2, [x28]
; CHECK-NEXT:    ldp x3, x4, [x2]
; CHECK-NEXT:    adds x5, x3, x1
; CHECK-NEXT:    b.hs [[SLOW:.*NewObjSlowPath0]]
; CHECK-NEXT:    cmp x5, x4
; CHECK-NEXT:    b.hi [[SLOW]]
; CHECK-NEXT:    str x0, [x3]
; CHECK-NEXT:    str x5, [x2]
; CHECK-NEXT:    mov x0, x3
; CHECK-NEXT:    b [[FIN:.*NewObjFin0]]
; CHECK-NEXT:  [[SLOW]]:
; CHECK-NEXT:    bl {{_?}}CJ_MCC_NewObject{{$}}
; CHECK-NEXT:  [[FIN]]:

; CHECK-LABEL: {{^_?}}new_array:
; CHECK:         ldr x4, [x28]
; CHECK-NEXT:    ldp x5, x6, [x4]
; CHECK-NEXT:    adds x7, x5, x2
; CHECK-NEXT:    b.hs [[SLOW:.*NewArraySlowPath0]]
; CHECK-NEXT:    cmp x7, x6
; CHECK-NEXT:    b.hi [[SLOW]]
; CHECK-NEXT:    stp x0, x1, [x5]
; CHECK-NEXT:    str x7, [x4]
; CHECK-NEXT:    mov x0, x5
; CHECK-NEXT:    b [[FIN:.*NewArrayFin0]]
; CHECK-NEXT:  [[SLOW]]:
; CHECK-NEXT:    bl {{_?}}CJ_MCC_NewArray{{$}}
; CHECK-NEXT:  [[FIN]]:

declare ptr addrspace(1) @CJ_MCC_NewObject(ptr, i32)
declare ptr addrspace(1) @CJ_MCC_NewArray(ptr, i64, i64)
declare token @llvm.cj.gc.statepoint(i64 immarg, i32 immarg, ptr, i32 immarg, i32 immarg, ...)
declare token @llvm.experimental.gc.statepoint.p0(i64 immarg, i32 immarg, ptr, i32 immarg, i32 immarg, ...)
declare ptr addrspace(1) @llvm.experimental.gc.result.p1(token)

define ptr addrspace(1) @new_object(ptr %ti) gc "cangjie" {
  %t = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(ptr addrspace(1) (ptr, i32)) @CJ_MCC_NewObject, i32 2, i32 0, ptr %ti, i32 24, i32 0, i32 0)
  %r = call ptr addrspace(1) @llvm.experimental.gc.result.p1(token %t)
  ret ptr addrspace(1) %r
}

define ptr addrspace(1) @new_array(ptr %ti, i64 %len, i64 %size) gc "cangjie" {
  %t = call token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(i64 6, i32 0, ptr elementtype(ptr addrspace(1) (ptr, i64, i64)) @CJ_MCC_NewArray, i32 3, i32 0, ptr %ti, i64 %len, i64 %size)
  %r = call ptr addrspace(1) @llvm.experimental.gc.result.p1(token %t)
  ret ptr addrspace(1) %r
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}
