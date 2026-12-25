; RUN: llc -mtriple=aarch64-linux-gnu -verify-machineinstrs < %s | FileCheck %s
; RUN: llc -mtriple=arm64-apple-darwin -verify-machineinstrs < %s | FileCheck %s
; RUN: llc -mtriple=aarch64-linux-gnu -filetype=obj < %s | llvm-objdump -d - | FileCheck %s --check-prefix=OBJ
; RUN: llc -mtriple=arm64-apple-darwin -filetype=obj < %s | llvm-objdump -d - | FileCheck %s --check-prefix=OBJ

; Inline safepoint poll uses ldr + tbz (2 hot instructions, 20 bytes total,
; matching AArch64InstrInfo::getInstSizeInBytes) instead of ldr + tst + b.eq.

@CJ_MCC_HandleSafepoint.CJStubGV = internal global ptr @CJ_MCC_HandleSafepoint

declare void @CJ_MCC_HandleSafepoint() "gc-safepoint"
declare token @llvm.experimental.gc.statepoint.p0(i64 immarg, i32 immarg, ptr, i32 immarg, i32 immarg, ...)

; CHECK-LABEL: {{^_?}}inline_poll:
; CHECK:         ldr x9, [x28, #48]
; CHECK-NOT:     tst x9, #0x1
; CHECK-NEXT:    tbz w9, #0, [[END:.*tmp[0-9]+]]
; CHECK-NEXT:    adrp x9, {{_?}}CJ_MCC_HandleSafepoint.CJStubGV
; CHECK-NEXT:    ldr x9, [x9, {{:lo12:|_?}}CJ_MCC_HandleSafepoint.CJStubGV
; CHECK-NEXT:    blr x9
; CHECK-NEXT:  {{.*tmp[0-9]+}}:
; CHECK-NEXT:  [[END]]:

; OBJ-LABEL: <{{_?inline_poll|ltmp0}}>:
; OBJ:         ldr x9, [x28, #0x30]
; OBJ-NEXT:    tbz w9, #0x0,
; OBJ-NEXT:    adrp x9,
; OBJ-NEXT:    ldr x9, [x9]
; OBJ-NEXT:    blr x9

define void @inline_poll() gc "cangjie" {
entry:
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 3, i32 0, ptr elementtype(void ()) @CJ_MCC_HandleSafepoint, i32 0, i32 0, i32 0, i32 0)
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}
