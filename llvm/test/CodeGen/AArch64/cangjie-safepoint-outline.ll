; RUN: llc -mtriple=aarch64-linux-gnu -cj-safepoint-outline -stop-after=cj-barrier-lowering < %s | FileCheck %s --check-prefix=IR
; RUN: llc -mtriple=aarch64-linux-gnu -cj-safepoint-outline -verify-machineinstrs < %s | FileCheck %s --check-prefix=ASM
; RUN: llc -mtriple=aarch64-linux-gnu -stop-after=cj-barrier-lowering < %s | FileCheck %s --check-prefix=OFF --implicit-check-not=CJ_Safepoint_Stub
; RUN: llc -mtriple=aarch64-linux-gnu -cj-safepoint-outline -start-after=cj-barrier-lowering < %s | FileCheck %s --check-prefix=RAW --implicit-check-not=CJStubGV

; Outlining sends every safepoint in the module to one shared stub. The calls
; stay statepoints, with the SafepointStub ID.
; IR-LABEL: define void @one()
; IR:         statepoint.p0(i64 4, i32 0, ptr elementtype(void ()) @CJ_Safepoint_Stub,
; IR:         statepoint.p0(i64 4, i32 0, ptr elementtype(void ()) @CJ_Safepoint_Stub,
; IR-LABEL: define void @two()
; IR:         statepoint.p0(i64 4, i32 0, ptr elementtype(void ()) @CJ_Safepoint_Stub,
; IR:       define private void @CJ_Safepoint_Stub()
; IR-NOT:   define {{.*}}CJ_Safepoint_Stub

; ASM-LABEL: one:
; ASM:         bl .LCJ_Safepoint_Stub
; ASM:         bl .LCJ_Safepoint_Stub
; ASM-NOT:     CJ_MCC_HandleSafepoint
; ASM-LABEL: two:
; ASM:         bl .LCJ_Safepoint_Stub
; ASM-NOT:     CJ_MCC_HandleSafepoint
; ASM:       .LCJ_Safepoint_Stub:
; ASM:         CJ_MCC_HandleSafepoint

; Only CJ_Safepoint_Stub holds the outlined check. A safepoint that was not
; redirected to it must not leave an unreachable copy after the function body.
; RAW-LABEL: one:
; RAW-COUNT-2: bl CJ_MCC_HandleSafepoint
; RAW:         br x9
; RAW-NEXT:  .Lcj_return_ok{{[0-9]+}}:
; RAW-NEXT:    ret{{$}}
; RAW-NEXT:  .Lfunc_end
; RAW-LABEL: two:
; RAW:         bl CJ_MCC_HandleSafepoint
; RAW:         br x9
; RAW-NEXT:  .Lcj_return_ok{{[0-9]+}}:
; RAW-NEXT:    ret{{$}}
; RAW-NEXT:  .Lfunc_end

; OFF-COUNT-3: statepoint.p0(i64 3, i32 0, ptr elementtype(void ()) @CJ_MCC_HandleSafepoint,

declare void @CJ_MCC_HandleSafepoint()
declare token @llvm.experimental.gc.statepoint.p0(i64, i32, ptr, i32, i32, ...)

define void @one() gc "cangjie" {
  %t = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 3, i32 0, ptr elementtype(void ()) @CJ_MCC_HandleSafepoint, i32 0, i32 0, i32 0, i32 0)
  %u = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 3, i32 0, ptr elementtype(void ()) @CJ_MCC_HandleSafepoint, i32 0, i32 0, i32 0, i32 0)
  ret void
}

define void @two() gc "cangjie" {
  %t = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 3, i32 0, ptr elementtype(void ()) @CJ_MCC_HandleSafepoint, i32 0, i32 0, i32 0, i32 0)
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}
