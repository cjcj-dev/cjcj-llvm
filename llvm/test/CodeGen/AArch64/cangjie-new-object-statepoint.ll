; RUN: llc -mtriple=aarch64-linux-gnu -verify-machineinstrs < %s | FileCheck %s
; RUN: llc -mtriple=arm64-apple-darwin -verify-machineinstrs < %s | FileCheck %s

; The allocation statepoint keeps CJ_MCC_NewObject as its slow path behind the
; inline TLAB bump, and gets one stack map entry. The other entry is the return
; poll.
; CHECK-LABEL: {{^_?}}alloc:
; CHECK-NOT:     CJ_MCC_NewObjectFast
; CHECK:         ldr x2, [x28]
; CHECK:         b.gt [[SLOW:.*LNewObjSlowPath0]]
; CHECK:       [[SLOW]]:
; CHECK-NEXT:    bl {{_?}}CJ_MCC_NewObject{{$}}
; CHECK-NEXT:  {{.*}}LNewObjFin0:
; CHECK-NEXT:  [[PC:.*tmp[0-9]+]]:
; CHECK-NOT:   {{tmp[0-9]+}}:
; CHECK:       [[RET:.*cj_return_pc0]]:
; CHECK-LABEL: stack_map.{{_?}}alloc:
; CHECK:         StackMapItem nums:2
; CHECK:         [[PC]]-{{_?}}alloc
; CHECK:         [[RET]]-{{_?}}alloc
; CHECK-NOT:     -{{_?}}alloc{{$}}
; CHECK:         RegNums:

declare ptr addrspace(1) @CJ_MCC_NewObject(ptr, i32)
declare token @llvm.experimental.gc.statepoint.p0(i64, i32, ptr, i32, i32, ...)
declare ptr addrspace(1) @llvm.experimental.gc.result.p1(token)

define ptr addrspace(1) @alloc(ptr %ti) gc "cangjie" {
  %t = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(ptr addrspace(1) (ptr, i32)) @CJ_MCC_NewObject, i32 2, i32 0, ptr %ti, i32 24, i32 0, i32 0)
  %r = call ptr addrspace(1) @llvm.experimental.gc.result.p1(token %t)
  ret ptr addrspace(1) %r
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}
