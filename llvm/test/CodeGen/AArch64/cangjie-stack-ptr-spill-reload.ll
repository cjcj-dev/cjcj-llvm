; RUN: llc -O2 -verify-machineinstrs -mtriple=aarch64-unknown-linux-gnu -cangjie-stack-check-size=16 < %s -o %t.linux
; RUN: FileCheck %s --check-prefixes=CHECK,ELF < %t.linux
; RUN: llc -O2 -verify-machineinstrs -mtriple=arm64-apple-darwin -cangjie-stack-check-size=16 < %s -o %t.darwin
; RUN: FileCheck %s --check-prefixes=CHECK,MACHO < %t.darwin

; Verify that CJStackPointerInserter decodes zero-offset AArch64 LDRXui and
; STRXui stack accesses even though AArch64InstrInfo::isLoadFromStackSlot /
; isStoreToStackSlot do not populate the 3-arg MemBytes output (leaving it 0):
; 1. A stack-passed pointer argument loaded via LDRXui into a callee-saved GPR
;    must be tracked in SPRegIdx across a managed call statepoint.
; 2. When 11 live pointer arguments exceed the available callee-saved GPRs and
;    spill via STRXui / reload via LDRXui across a managed call, all 11 live
;    pointers must be covered across SPRegIdx + SPSlotIdx at the call site.

declare void @CJ_MCC_StackCheck() "cj-stack-check"
declare void @callee()
declare token @llvm.cj.gc.statepoint(i64 immarg, i32 immarg, ptr, i32 immarg, i32 immarg, ...)
declare token @llvm.experimental.gc.statepoint.p0(i64 immarg, i32 immarg, ptr, i32 immarg, i32 immarg, ...)

; Case 1: %ret (x8), %p0 (x0), and stack-passed %stack_p0 (loaded via LDRXui
; from fixed stack offset 0) are all live across @callee -> all 3 must be
; present in SPRegIdx at the call statepoint (3 callee-saved regs: x19, x20, x21).
; ELF-LABEL:   .Lstack_map.sret_mut_10args:
; MACHO-LABEL: .Lstack_map._sret_mut_10args:
; CHECK:       [RegIdx: -1, SlotIdx: -1, LNIdx: -1, DerivedStartIdx: -1, SPRegIdx: 0, SPSlotIdx: 0]
; CHECK:       [RegIdx: -1, SlotIdx: -1, LNIdx: -1, DerivedStartIdx: -1, SPRegIdx: 1, SPSlotIdx: -1]
; CHECK:       RegNums: 2{{$}}
; CHECK:       #Idx[0]: (0x101=257), x0, x8{{$}}
; CHECK:       #Idx[1]: (0x380000=3670016), x19, x20, x21{{$}}
; CHECK:       #SlotsNums: 1{{$}}
define void @sret_mut_10args(ptr sret([16 x i8]) %ret, ptr %p0,
                             i64 %a1, i64 %a2, i64 %a3, i64 %a4,
                             i64 %a5, i64 %a6, i64 %a7,
                             ptr %stack_p0) "frame-pointer"="all" gc "cangjie" {
entry:
  %buf = alloca [64 x i8], align 16
  store volatile i8 0, ptr %buf
  %sc = call cangjiegccc token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(i64 5, i32 0, ptr elementtype(void ()) @CJ_MCC_StackCheck, i32 0, i32 0)
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 1, i32 0, ptr elementtype(void ()) @callee, i32 0, i32 0, i32 0, i32 0)
  store volatile i64 1, ptr %ret
  store volatile i64 2, ptr %p0
  store volatile i64 3, ptr %stack_p0
  ret void
}

; Case 2: 11 live AS0 pointer arguments across @callee (x0..x7 + 3 stack args;
; x28 is reserved as CJ thread pointer, leaving 9 callee-saved GPRs x19..x27 so
; at least 2 pointers must live in stack slots via STRXui/LDRXui or fixed slots).
; Verify that @callee's statepoint tracks BOTH SPRegIdx (all 9 callee-saved
; GPRs x19..x27 = 0xff80000) AND SPSlotIdx (the 2 stack-resident pointers).
; ELF-LABEL:   .Lstack_map.spill_11_ptrs:
; MACHO-LABEL: .Lstack_map._spill_11_ptrs:
; CHECK:       [RegIdx: -1, SlotIdx: -1, LNIdx: -1, DerivedStartIdx: -1, SPRegIdx: 0, SPSlotIdx: 0]
; CHECK:       [RegIdx: -1, SlotIdx: -1, LNIdx: -1, DerivedStartIdx: -1, SPRegIdx: 1, SPSlotIdx: 1]
; CHECK:       RegNums: 2{{$}}
; CHECK:       #Idx[0]: (0xff=255), x0, x1, x2, x3, x4, x5, x6, x7{{$}}
; ELF:         #Idx[1]: (0xff80000=267911168), x19, x20, x21, x22, x23, x24, x25, x26, x27{{$}}
; MACHO:       #Idx[1]: (0x7f80000=133693440), x19, x20, x21, x22, x23, x24, x25, x26{{$}}
; CHECK:       #SlotsNums: 2{{$}}
; ELF:         #Idx[0]: BaseOffset: 112, SlotBits: 0x7[ 112 104 96 ]{{$}}
; ELF:         #Idx[1]: BaseOffset: 24, SlotBits: 0x1001[ 24 -72 ]{{$}}
; MACHO:       #Idx[0]: BaseOffset: 32, SlotBits: 0x7[ 32 24 16 ]{{$}}
; MACHO:       #Idx[1]: BaseOffset: -136, SlotBits: 0x7[ -136 -144 -152 ]{{$}}
define void @spill_11_ptrs(ptr %p0, ptr %p1, ptr %p2, ptr %p3,
                           ptr %p4, ptr %p5, ptr %p6, ptr %p7,
                           ptr %p8, ptr %p9, ptr %p10) "frame-pointer"="all" gc "cangjie" {
entry:
  %buf = alloca [64 x i8], align 16
  store volatile i8 0, ptr %buf
  %sc = call cangjiegccc token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(i64 5, i32 0, ptr elementtype(void ()) @CJ_MCC_StackCheck, i32 0, i32 0)
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 2, i32 0, ptr elementtype(void ()) @callee, i32 0, i32 0, i32 0, i32 0)
  store volatile i64 0, ptr %p0
  store volatile i64 1, ptr %p1
  store volatile i64 2, ptr %p2
  store volatile i64 3, ptr %p3
  store volatile i64 4, ptr %p4
  store volatile i64 5, ptr %p5
  store volatile i64 6, ptr %p6
  store volatile i64 7, ptr %p7
  store volatile i64 8, ptr %p8
  store volatile i64 9, ptr %p9
  store volatile i64 10, ptr %p10
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}
