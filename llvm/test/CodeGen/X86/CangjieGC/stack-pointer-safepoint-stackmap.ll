; RUN: llc --cangjie-pipeline -O2 --cj-safepoint-outline=false -mtriple=x86_64-unknown-linux-gnu \
; RUN:   -verify-machineinstrs < %s | FileCheck %s --check-prefixes=CHECK,INLINE,X86
; RUN: llc --cangjie-pipeline -O2 --cj-safepoint-outline=true -mtriple=x86_64-unknown-linux-gnu \
; RUN:   -verify-machineinstrs < %s | FileCheck %s --check-prefixes=CHECK,OUTLINE,X86
; RUN: llc --cangjie-pipeline -O2 --cj-safepoint-outline=false -mtriple=aarch64-unknown-linux-gnu \
; RUN:   -verify-machineinstrs < %s | FileCheck %s --check-prefixes=CHECK,INLINE,AARCH64
; RUN: llc --cangjie-pipeline -O2 --cj-safepoint-outline=true -mtriple=aarch64-unknown-linux-gnu \
; RUN:   -verify-machineinstrs < %s | FileCheck %s --check-prefixes=CHECK,OUTLINE,AARCH64
;
; End-to-end CodeGen + StackMap emission check:
; - "cj-runtime" calls (CJ_MCC_NewObjectFast, CJ_MCC_NewArray) must record live
;   stack pointers in SPRegIdx or SPSlotIdx.
; - Standard "gc-safepoint" polls (ID 3 inline CJ_MCC_HandleSafepoint and ID 4
;   outlined CJ_Safepoint_Stub) must emit exact caller-saved SP register bits
;   into the final StackMap register table.
; - Non-standard "gc-safepoint" calls with ID != 3/4 use RecordAllRefInReg=false
;   and stay aligned under the callee-saved filter.

target datalayout = "e-m:e-p:64:64-p1:64:64-i64:64-n8:16:32:64-S128"

@CJ_MCC_HandleSafepoint.CJStubGV = internal global void ()* @CJ_MCC_HandleSafepoint

declare token @llvm.cj.gc.statepoint(...)
declare i8 addrspace(1)* @llvm.cj.gc.result.p1i8(token)
declare i8 addrspace(1)* @CJ_MCC_NewObjectFast(i8*, i32) #0
declare i8 addrspace(1)* @CJ_MCC_NewArray(i8*, i64, i64) #0
declare void @CJ_MCC_HandleSafepoint() #1
declare void @custom_poll_attr() #1

; CHECK-LABEL: .Lstack_map.runtime_new_object:
; CHECK: {{(#|//)\[}}RegIdx: -1, SlotIdx: -1, LNIdx: -1, DerivedStartIdx: -1, SPRegIdx: 0, SPSlotIdx: -1]
; X86: #Idx[0]: (0x8=8), rbx
; AARCH64: #Idx[0]: (0x80000=524288), x19
define i64 @runtime_new_object(i64* %sp, i8* %ti) gc "cangjie" {
entry:
  %tok = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, i8 addrspace(1)* (i8*, i32)* @CJ_MCC_NewObjectFast, i32 2, i32 0, i8* %ti, i32 32)
  %obj = call i8 addrspace(1)* @llvm.cj.gc.result.p1i8(token %tok)
  %v = load volatile i64, i64* %sp, align 8
  ret i64 %v
}

; CHECK-LABEL: .Lstack_map.runtime_new_array:
; CHECK: {{(#|//)\[}}RegIdx: -1, SlotIdx: -1, LNIdx: -1, DerivedStartIdx: -1, SPRegIdx: 0, SPSlotIdx: -1]
; X86: #Idx[0]: (0x8=8), rbx
; AARCH64: #Idx[0]: (0x80000=524288), x19
define i64 @runtime_new_array(i64* %sp, i8* %ti) gc "cangjie" {
entry:
  %tok = call token (...) @llvm.cj.gc.statepoint(i64 6, i32 0, i8 addrspace(1)* (i8*, i64, i64)* @CJ_MCC_NewArray, i32 3, i32 0, i8* %ti, i64 4, i64 32)
  %arr = call i8 addrspace(1)* @llvm.cj.gc.result.p1i8(token %tok)
  %v = load volatile i64, i64* %sp, align 8
  ret i64 %v
}

; Incoming %sp stays in a caller-saved argument register across the safepoint
; poll; verify both SPRegIdx and the exact encoded register bit (rdi / x0).
; CHECK-LABEL: .Lstack_map.safepoint_caller_saved_reg:
; INLINE: {{(#|//)\[}}RegIdx: -1, SlotIdx: -1, LNIdx: -1, DerivedStartIdx: -1, SPRegIdx: 0, SPSlotIdx: -1]
; OUTLINE: {{(#|//)\[}}RegIdx: -1, SlotIdx: -1, LNIdx: -1, DerivedStartIdx: -1, SPRegIdx: 0, SPSlotIdx: -1]
; X86: #Idx[0]: (0x20=32), rdi
; AARCH64: #Idx[0]: (0x1=1), x0
define i64 @safepoint_caller_saved_reg(i64* %sp) gc "cangjie" {
entry:
  %tok = call cangjiegccc token (...) @llvm.cj.gc.statepoint(i64 3, i32 0, void ()* @CJ_MCC_HandleSafepoint, i32 0, i32 0)
  %v = load volatile i64, i64* %sp, align 8
  ret i64 %v
}

; Multiple caller-saved argument stack pointers across a standard safepoint poll
; must all be encoded into the final bitmask (rdi+rsi+rdx on X86, x0+x1+x2 on
; AArch64) under both inline (ID 3) and outlined (ID 4) lowering.
; CHECK-LABEL: .Lstack_map.safepoint_multi_caller_saved_regs:
; CHECK: {{(#|//)\[}}RegIdx: -1, SlotIdx: -1, LNIdx: -1, DerivedStartIdx: -1, SPRegIdx: 0, SPSlotIdx: -1]
; X86: #Idx[0]: (0x32=50), rdx, rsi, rdi
; AARCH64: #Idx[0]: (0x7=7), x0, x1, x2
define i64 @safepoint_multi_caller_saved_regs(i64* %sp0, i64* %sp1, i64* %sp2) gc "cangjie" {
entry:
  %tok = call cangjiegccc token (...) @llvm.cj.gc.statepoint(i64 3, i32 0, void ()* @CJ_MCC_HandleSafepoint, i32 0, i32 0)
  %v0 = load volatile i64, i64* %sp0, align 8
  %v1 = load volatile i64, i64* %sp1, align 8
  %v2 = load volatile i64, i64* %sp2, align 8
  %s0 = add i64 %v0, %v1
  %s1 = add i64 %s0, %v2
  ret i64 %s1
}

; Non-standard "gc-safepoint" call with ID=0 lowers with RecordAllRefInReg=false
; in StackMaps; caller-saved arg register is not emitted as SPRegIdx.
; CHECK-LABEL: .Lstack_map.nonstandard_attr_poll:
; CHECK: {{(#|//)\[}}RegIdx: -1, SlotIdx: -1, LNIdx: -1, DerivedStartIdx: -1, SPRegIdx: -1, SPSlotIdx: -1]
; CHECK: {{(#|//)}}RegNums: 0
define i64 @nonstandard_attr_poll(i64* %sp) gc "cangjie" {
entry:
  %tok = call cangjiegccc token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void ()* @custom_poll_attr, i32 0, i32 0)
  %v = load volatile i64, i64* %sp, align 8
  ret i64 %v
}

attributes #0 = { "cj-runtime" }
attributes #1 = { "gc-safepoint" }
