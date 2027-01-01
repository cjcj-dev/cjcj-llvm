; REQUIRES: x86-registered-target, aarch64-registered-target
; RUN: opt -passes=globaldce %s -o %t.bc
; RUN: llc -mtriple=x86_64-linux-gnu -filetype=obj %t.bc -o - | llvm-nm - | FileCheck %s --check-prefix=SYMS
; RUN: llc -mtriple=arm64-apple-darwin -filetype=obj %t.bc -o - | llvm-nm - | FileCheck %s --check-prefix=SYMS
; RUN: llc -mtriple=aarch64-w64-mingw32 -cj-safepoint-outline -filetype=obj %t.bc -o - | llvm-readobj -r - | FileCheck %s --check-prefix=COFF
; RUN: llc -mtriple=x86_64-linux-gnu -cj-safepoint-outline < %s | FileCheck %s --check-prefix=X86
; RUN: llc -mtriple=arm64-apple-darwin -cj-safepoint-outline < %s | FileCheck %s --check-prefix=ARM
; RUN: llc -mtriple=x86_64-linux-gnu < %s | FileCheck %s --check-prefix=INLINE
; RUN: llc -mtriple=x86_64-linux-gnux32 < %s | FileCheck %s --check-prefixes=X32,CALL
; RUN: llc -mtriple=x86_64-linux-gnux32 -cj-safepoint-outline < %s | FileCheck %s --check-prefixes=X32,JUMP
; RUN: llc -mtriple=arm64_32-apple-watchos < %s | FileCheck %s --check-prefix=ARM32

; An inline poll still falls through when the statepoint was marked tail.
; INLINE-LABEL: poll:
; INLINE: testb $1, 48(%r15)
; INLINE: retq
; INLINE: callq *{{.*}}CJ_MCC_HandleSafepoint.CJStubGV(%rip)

; The code pointer slot is only four bytes wide on ILP32.
; X32: movl .LCJ_MCC_HandleSafepoint.CJStubGV(%rip), %r11d
; CALL-NEXT: callq *%r11
; JUMP-NEXT: jmpq *%r11
; X32: .long CJ_MCC_HandleSafepoint
; ARM32: ldr w9, [x9, l_CJ_MCC_HandleSafepoint.CJStubGV@PAGEOFF]
; ARM32-NEXT: blr x9
; ARM32: ldr w9, [x9, _CJ_MCC_HandleReturnSafepoint@GOTPAGEOFF]
; ARM32: .long _CJ_MCC_HandleSafepoint

; Only the machine expansion uses the slot, so global DCE can remove it.
; SYMS-DAG: U {{_?}}CJ_MCC_HandleSafepoint{{$}}
; SYMS-DAG: {{[dDsS]}} {{_?}}CJ_MCC_HandleSafepoint.CJStubGV
; COFF: IMAGE_REL_ARM64_PAGEBASE_REL21 CJ_MCC_HandleSafepoint.CJStubGV
; COFF: IMAGE_REL_ARM64_PAGEOFFSET_12L CJ_MCC_HandleSafepoint.CJStubGV
; COFF: IMAGE_REL_ARM64_ADDR64 CJ_MCC_HandleSafepoint

; If the slot still exists, its private label is target dependent.
; X86: jmpq *[[SLOT:.LCJ_MCC_HandleSafepoint.CJStubGV]](%rip)
; X86: [[SLOT]]:
; ARM: adrp x9, [[SLOT:l_CJ_MCC_HandleSafepoint.CJStubGV]]@PAGE
; ARM: ldr x9, [x9, [[SLOT]]@PAGEOFF]
; ARM: [[SLOT]]:
@CJ_MCC_HandleSafepoint.CJStubGV = private global ptr @CJ_MCC_HandleSafepoint
declare void @CJ_MCC_HandleSafepoint()
declare token @llvm.experimental.gc.statepoint.p0(i64, i32, ptr, i32, i32, ...)

define void @poll() gc "cangjie" {
  %sp = tail call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 3, i32 0, ptr elementtype(void ()) @CJ_MCC_HandleSafepoint, i32 0, i32 0, i32 0, i32 0)
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}
