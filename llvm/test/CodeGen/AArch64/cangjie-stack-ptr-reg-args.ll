; RUN: llc -O2 -verify-machineinstrs -mtriple=aarch64-unknown-linux-gnu -cangjie-stack-check-size=16 < %s -o %t.linux
; RUN: FileCheck %s --check-prefixes=CHECK,ELF < %t.linux
; RUN: llc -O2 -verify-machineinstrs -mtriple=arm64-apple-darwin -cangjie-stack-check-size=16 < %s -o %t.darwin
; RUN: FileCheck %s --check-prefixes=CHECK,MACHO < %t.darwin

; Verify that CJStackPointerInserter maps AArch64 DWARF argument registers 0..8
; to 64-bit X0..X8 (not 32-bit W0..W8), so register-passed stack pointers
; (sret in x8, AS0 ptr args in x0..x7, record_mut this in x0) are preserved in
; stackmaps at the entry stack check and across managed calls.

declare void @CJ_MCC_StackCheck() "cj-stack-check"
declare void @callee()
declare token @llvm.cj.gc.statepoint(i64 immarg, i32 immarg, ptr, i32 immarg, i32 immarg, ...)
declare token @llvm.experimental.gc.statepoint.p0(i64 immarg, i32 immarg, ptr, i32 immarg, i32 immarg, ...)

; Entry stack check must record x0 (%p), x1 (%obj), and x8 (%ret) in SPRegIdx
; (0x103 = x0 | x1 | x8), and the call statepoint must keep %ret and %p tracked
; in SPRegIdx (not dropped to -1).
; ELF-LABEL:   .Lstack_map.sret_and_ptr_args:
; MACHO-LABEL: .Lstack_map._sret_and_ptr_args:
; CHECK:       [RegIdx: -1, SlotIdx: -1, LNIdx: -1, DerivedStartIdx: -1, SPRegIdx: [[SC_IDX:[0-9]+]], SPSlotIdx: -1]
; CHECK:       [RegIdx: -1, SlotIdx: -1, LNIdx: -1, DerivedStartIdx: -1, SPRegIdx: [[CALL_IDX:[0-9]+]], SPSlotIdx: -1]
; CHECK:       RegNums: 2{{$}}
; CHECK-DAG:   (0x103=259), x0, x1, x8{{$}}
; CHECK-DAG:   (0x180000=1572864), x19, x20{{$}}
define void @sret_and_ptr_args(ptr sret([16 x i8]) %ret, ptr %p,
                               ptr addrspace(1) %obj) "frame-pointer"="all" gc "cangjie" {
entry:
  %buf = alloca [64 x i8], align 16
  store volatile i8 0, ptr %buf
  %sc = call cangjiegccc token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(i64 5, i32 0, ptr elementtype(void ()) @CJ_MCC_StackCheck, i32 0, i32 0)
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 1, i32 0, ptr elementtype(void ()) @callee, i32 0, i32 0, i32 0, i32 0)
  store volatile i64 42, ptr %ret
  store volatile i64 99, ptr %p
  ret void
}

; record_mut `this` (x0) is a potential derived stack pointer and must stay
; tracked across the call statepoint in SPRegIdx.
; ELF-LABEL:   .Lstack_map.record_mut_this_arg:
; MACHO-LABEL: .Lstack_map._record_mut_this_arg:
; CHECK:       [RegIdx: -1, SlotIdx: -1, LNIdx: -1, DerivedStartIdx: -1, SPRegIdx: [[MUT_SC:[0-9]+]], SPSlotIdx: -1]
; CHECK:       [RegIdx: -1, SlotIdx: -1, LNIdx: -1, DerivedStartIdx: -1, SPRegIdx: [[MUT_CALL:[0-9]+]], SPSlotIdx: -1]
; CHECK:       RegNums: 2{{$}}
; CHECK-DAG:   (0x3=3), x0, x1{{$}}
; CHECK-DAG:   (0x80000=524288), x19{{$}}
define void @record_mut_this_arg(ptr addrspace(1) %this,
                                 ptr addrspace(1) %bp) "record_mut" "frame-pointer"="all" gc "cangjie" {
entry:
  %buf = alloca [64 x i8], align 16
  store volatile i8 0, ptr %buf
  %sc = call cangjiegccc token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(i64 5, i32 0, ptr elementtype(void ()) @CJ_MCC_StackCheck, i32 0, i32 0)
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 2, i32 0, ptr elementtype(void ()) @callee, i32 0, i32 0, i32 0, i32 0)
  store volatile i64 7, ptr addrspace(1) %this
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}
