; RUN: llc -O2 -verify-machineinstrs -mtriple=x86_64-unknown-linux-gnu < %s -o %t.linux
; RUN: FileCheck %s --check-prefixes=CHECK,ELF < %t.linux
; RUN: llc -O2 -verify-machineinstrs -mtriple=x86_64-apple-darwin < %s -o %t.darwin
; RUN: FileCheck %s --check-prefixes=CHECK,MACHO < %t.darwin
; RUN: llc -O2 -verify-machineinstrs -mtriple=x86_64-w64-mingw32 < %s -o %t.win64
; RUN: FileCheck %s --check-prefix=WIN64 < %t.win64

; Verify that CJStackPointerInserter::parseFuncArgPointers matches
; CC_X86_64_I128 on x86_64 SysV (Linux and Darwin):
; 1. When GPR == 5 before i128, i128 goes wholly on the stack and leaves r9
;    (DWARF reg 9, bit 0x200) free for a subsequent pointer argument.
; 2. When GPR == 6 and StackOffset % 16 == 8 before i128, i128 is aligned to
;    16 bytes on the stack, placing the following pointer argument at
;    rbp+48 (StackOffset 32) instead of misclassifying the high 64 bits of
;    i128 at rbp+40 (StackOffset 24) as a live pointer root.

declare void @CJ_MCC_StackCheck() "cj-stack-check"
declare token @llvm.cj.gc.statepoint(i64 immarg, i32 immarg, ptr, i32 immarg, i32 immarg, ...)
declare void @sink(i128, ptr addrspace(1)) "gc-leaf-function"

; Case A: GPR == 5 before i128 -> %wide on stack, %p in %r9 (DWARF reg 9 = 0x200).
; ELF-LABEL:   .Lstack_map.sysv_i128_r9:
; MACHO-LABEL: .Lstack_map._sysv_i128_r9:
; CHECK:       #RegNums: 1{{$}}
; CHECK-NEXT:  #Idx[0]: (0x200=512), r9{{$}}
; CHECK-NEXT:  #SlotsNums: 0{{$}}
define void @sysv_i128_r9(i64 %a0, i64 %a1, i64 %a2, i64 %a3, i64 %a4,
                          i128 %wide, ptr addrspace(1) %p) "frame-pointer"="all" gc "cangjie" {
entry:
  %buf = alloca [64 x i8], align 16
  store volatile i8 0, ptr %buf
  %tok = call cangjiegccc token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(i64 5, i32 0, ptr elementtype(void ()) @CJ_MCC_StackCheck, i32 0, i32 0)
  call void @sink(i128 %wide, ptr addrspace(1) %p)
  ret void
}

; Case B: GPR == 6 and StackOffset == 8 before i128 -> 8B padding at rbp+24,
; %wide at rbp+32..48, %p at rbp+48 (NOT rbp+40!).
; ELF-LABEL:   .Lstack_map.sysv_i128_stack_align:
; MACHO-LABEL: .Lstack_map._sysv_i128_stack_align:
; CHECK:       #RegNums: 0{{$}}
; CHECK:       #SlotsNums: 1{{$}}
; CHECK-NEXT:  BaseOffset: 48, SlotBits: 0x1[ 48 ]{{$}}
define void @sysv_i128_stack_align(i64 %a0, i64 %a1, i64 %a2, i64 %a3, i64 %a4,
                                   i64 %a5, i64 %a6, i128 %wide,
                                   ptr addrspace(1) %p) "frame-pointer"="all" gc "cangjie" {
entry:
  %buf = alloca [64 x i8], align 16
  store volatile i8 0, ptr %buf
  %tok = call cangjiegccc token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(i64 5, i32 0, ptr elementtype(void ()) @CJ_MCC_StackCheck, i32 0, i32 0)
  call void @sink(i128 %wide, ptr addrspace(1) %p)
  ret void
}

; Case C: Two consecutive spilled i128 arguments when GPR == 5 still leave %r9
; available for %p.
; ELF-LABEL:   .Lstack_map.sysv_two_i128_r9:
; MACHO-LABEL: .Lstack_map._sysv_two_i128_r9:
; CHECK:       #RegNums: 1{{$}}
; CHECK-NEXT:  #Idx[0]: (0x200=512), r9{{$}}
; CHECK-NEXT:  #SlotsNums: 0{{$}}
define void @sysv_two_i128_r9(i64 %a0, i64 %a1, i64 %a2, i64 %a3, i64 %a4,
                              i128 %w0, i128 %w1, ptr addrspace(1) %p) "frame-pointer"="all" gc "cangjie" {
entry:
  %buf = alloca [64 x i8], align 16
  store volatile i8 0, ptr %buf
  %tok = call cangjiegccc token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(i64 5, i32 0, ptr elementtype(void ()) @CJ_MCC_StackCheck, i32 0, i32 0)
  %sum = add i128 %w0, %w1
  call void @sink(i128 %sum, ptr addrspace(1) %p)
  ret void
}

; Case D (Win64 control): GPR == 3 before i128 splits %wide across %r9 and
; an 8-byte aligned stack slot, placing %p 8 bytes after the high half.
; WIN64-LABEL: .Lstack_map.win64_i128_gpr3:
; WIN64:       #RegNums: 0{{$}}
; WIN64-NEXT:  #SlotsNums: 1{{$}}
; WIN64-NEXT:  #Idx[0]: BaseOffset: 56, SlotBits: 0x1[ 56 ]{{$}}
define void @win64_i128_gpr3(i64 %a0, i64 %a1, i64 %a2, i128 %wide,
                             ptr addrspace(1) %p) "frame-pointer"="all" gc "cangjie" {
entry:
  %buf = alloca [64 x i8], align 16
  store volatile i8 0, ptr %buf
  %tok = call cangjiegccc token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(i64 5, i32 0, ptr elementtype(void ()) @CJ_MCC_StackCheck, i32 0, i32 0)
  call void @sink(i128 %wide, ptr addrspace(1) %p)
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}
