; RUN: llc --cangjie-pipeline -O2 --cj-safepoint-outline=false -mtriple=x86_64-unknown-linux-gnu \
; RUN:   -verify-machineinstrs < %s | FileCheck %s --check-prefixes=CHECK,INLINE
; RUN: llc --cangjie-pipeline -O2 --cj-safepoint-outline=true -mtriple=x86_64-unknown-linux-gnu \
; RUN:   -verify-machineinstrs < %s | FileCheck %s --check-prefixes=CHECK,OUTLINE
; RUN: llc --cangjie-pipeline -O2 --cj-safepoint-outline=false -mtriple=aarch64-unknown-linux-gnu \
; RUN:   -verify-machineinstrs < %s | FileCheck %s --check-prefixes=CHECK,INLINE
; RUN: llc --cangjie-pipeline -O2 --cj-safepoint-outline=true -mtriple=aarch64-unknown-linux-gnu \
; RUN:   -verify-machineinstrs < %s | FileCheck %s --check-prefixes=CHECK,OUTLINE
;
; End-to-end CodeGen + StackMap emission check:
; - "cj-runtime" calls (CJ_MCC_NewObjectFast, CJ_MCC_NewArray) must record live
;   stack pointers in SPRegIdx or SPSlotIdx.
; - "gc-safepoint" polls (CJ_MCC_HandleSafepoint, both inline and outlined
;   SafepointStub) must record live caller-saved stack-pointer registers in
;   SPRegIdx without spilling them in FixupStatepointCallerSaved.

target datalayout = "e-m:e-p:64:64-p1:64:64-i64:64-n8:16:32:64-S128"

@CJ_MCC_HandleSafepoint.CJStubGV = internal global void ()* @CJ_MCC_HandleSafepoint

declare token @llvm.cj.gc.statepoint(...)
declare i8 addrspace(1)* @llvm.cj.gc.result.p1i8(token)
declare i8 addrspace(1)* @CJ_MCC_NewObjectFast(i8*, i32) #0
declare i8 addrspace(1)* @CJ_MCC_NewArray(i8*, i64, i64) #0
declare void @CJ_MCC_HandleSafepoint() #1

; CHECK-LABEL: .Lstack_map.runtime_new_object:
; CHECK: {{(#|//)\[}}RegIdx: -1, SlotIdx: -1, LNIdx: -1, DerivedStartIdx: -1, SPRegIdx: {{([0-9]+, SPSlotIdx: -?[0-9]+|-1, SPSlotIdx: [0-9]+)}}]
define i64 @runtime_new_object(i64* %sp, i8* %ti) gc "cangjie" {
entry:
  %tok = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, i8 addrspace(1)* (i8*, i32)* @CJ_MCC_NewObjectFast, i32 2, i32 0, i8* %ti, i32 32)
  %obj = call i8 addrspace(1)* @llvm.cj.gc.result.p1i8(token %tok)
  %v = load volatile i64, i64* %sp, align 8
  ret i64 %v
}

; CHECK-LABEL: .Lstack_map.runtime_new_array:
; CHECK: {{(#|//)\[}}RegIdx: -1, SlotIdx: -1, LNIdx: -1, DerivedStartIdx: -1, SPRegIdx: {{([0-9]+, SPSlotIdx: -?[0-9]+|-1, SPSlotIdx: [0-9]+)}}]
define i64 @runtime_new_array(i64* %sp, i8* %ti) gc "cangjie" {
entry:
  %tok = call token (...) @llvm.cj.gc.statepoint(i64 6, i32 0, i8 addrspace(1)* (i8*, i64, i64)* @CJ_MCC_NewArray, i32 3, i32 0, i8* %ti, i64 4, i64 32)
  %arr = call i8 addrspace(1)* @llvm.cj.gc.result.p1i8(token %tok)
  %v = load volatile i64, i64* %sp, align 8
  ret i64 %v
}

; Incoming %sp stays in a caller-saved argument register across the safepoint
; poll; both inline and outlined polls must emit a non-empty SPRegIdx.
; CHECK-LABEL: .Lstack_map.safepoint_caller_saved_reg:
; INLINE: {{(#|//)\[}}RegIdx: -1, SlotIdx: -1, LNIdx: -1, DerivedStartIdx: -1, SPRegIdx: 0, SPSlotIdx: -1]
; OUTLINE: {{(#|//)\[}}RegIdx: -1, SlotIdx: -1, LNIdx: -1, DerivedStartIdx: -1, SPRegIdx: 0, SPSlotIdx: -1]
define i64 @safepoint_caller_saved_reg(i64* %sp) gc "cangjie" {
entry:
  %tok = call cangjiegccc token (...) @llvm.cj.gc.statepoint(i64 3, i32 0, void ()* @CJ_MCC_HandleSafepoint, i32 0, i32 0)
  %v = load volatile i64, i64* %sp, align 8
  ret i64 %v
}

attributes #0 = { "cj-runtime" }
attributes #1 = { "gc-safepoint" }
