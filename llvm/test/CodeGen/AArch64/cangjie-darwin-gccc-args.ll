; RUN: llc -O2 -verify-machineinstrs -mtriple=arm64-apple-darwin -cangjie-stack-check-size=16 -stop-after=cangjie-stack-pointer-inserter < %s | FileCheck %s

; Verify that CJStackPointerInserter::parseFuncArgPointers uses AAPCS64 (not
; DarwinPCS) for CallingConv::CangjieGC on arm64-apple-darwin, matching
; AArch64TargetLowering::CCAssignFnForCall / AArch64FastISel::CCAssignFnForCall,
; while keeping DarwinPCS for CallingConv::C on arm64-apple-darwin:
; 1. cangjiegccc: i128 at odd GPR aligns to x2:x3, placing %p in $x4.
; 2. cangjiegccc: sub-64-bit stack args take 8-byte slots (0, 8), placing %p at
;    offset 16 (%fixed-stack.0).
; 3. C cc (control): i128 at odd GPR uses x1:x2, placing %p in $x3; two i8
;    stack args pack at offsets 0 and 1, placing %p at offset 8 (%fixed-stack.0).

declare void @CJ_MCC_StackCheck() "cj-stack-check"
declare token @llvm.cj.gc.statepoint(i64 immarg, i32 immarg, ptr, i32 immarg, i32 immarg, ...)

; Case A: cangjiegccc i128 after 1 i64 arg takes x2:x3 -> %p is in $x4.
; CHECK-LABEL: name: darwin_gccc_i128_odd_gpr
; CHECK:       STATEPOINT 5, 0, 0, @CJ_MCC_StackCheck, {{.*}} 2, 1, $x4,
define cangjiegccc void @darwin_gccc_i128_odd_gpr(i64 %a0, i128 %wide,
                                                  ptr addrspace(1) %p) "frame-pointer"="all" gc "cangjie" {
entry:
  %buf = alloca [64 x i8], align 16
  %pbuf = getelementptr i8, ptr %buf, i64 16
  %sc = call cangjiegccc token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(i64 5, i32 0, ptr elementtype(void ()) @CJ_MCC_StackCheck, i32 0, i32 0)
  store volatile i128 %wide, ptr %buf
  store volatile ptr addrspace(1) %p, ptr %pbuf
  ret void
}

; Case B: cangjiegccc two i8 stack args occupy offsets 0 and 8 -> %p is at
; offset 16 (%fixed-stack.0).
; CHECK-LABEL: name: darwin_gccc_sub64_stack_args
; CHECK:       - { id: 0, type: default, offset: 16, size: 8,
; CHECK:       STATEPOINT 5, 0, 0, @CJ_MCC_StackCheck, {{.*}} 2, 1, 1, 8, %fixed-stack.0, 0,
define cangjiegccc void @darwin_gccc_sub64_stack_args(i64 %a0, i64 %a1, i64 %a2,
                                                      i64 %a3, i64 %a4, i64 %a5,
                                                      i64 %a6, i64 %a7, i8 %b0,
                                                      i8 %b1, ptr addrspace(1) %p) "frame-pointer"="all" gc "cangjie" {
entry:
  %buf = alloca [64 x i8], align 16
  %pbuf = getelementptr i8, ptr %buf, i64 8
  %sc = call cangjiegccc token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(i64 5, i32 0, ptr elementtype(void ()) @CJ_MCC_StackCheck, i32 0, i32 0)
  store volatile i8 %b0, ptr %buf
  store volatile i8 %b1, ptr %buf
  store volatile ptr addrspace(1) %p, ptr %pbuf
  ret void
}

; Case C (DarwinPCS C cc control): i128 after 1 i64 arg takes x1:x2 -> %p in $x3.
; CHECK-LABEL: name: darwin_c_i128_odd_gpr
; CHECK:       STATEPOINT 5, 0, 0, @CJ_MCC_StackCheck, {{.*}} 2, 1, $x3,
define void @darwin_c_i128_odd_gpr(i64 %a0, i128 %wide,
                                   ptr addrspace(1) %p) "frame-pointer"="all" gc "cangjie" {
entry:
  %buf = alloca [64 x i8], align 16
  %pbuf = getelementptr i8, ptr %buf, i64 16
  %sc = call cangjiegccc token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(i64 5, i32 0, ptr elementtype(void ()) @CJ_MCC_StackCheck, i32 0, i32 0)
  store volatile i128 %wide, ptr %buf
  store volatile ptr addrspace(1) %p, ptr %pbuf
  ret void
}

; Case D (DarwinPCS C cc control): two i8 stack args pack at offsets 0, 1 ->
; %p is at offset 8 (%fixed-stack.0).
; CHECK-LABEL: name: darwin_c_sub64_stack_args
; CHECK:       - { id: 0, type: default, offset: 8, size: 8,
; CHECK:       STATEPOINT 5, 0, 0, @CJ_MCC_StackCheck, {{.*}} 2, 1, 1, 8, %fixed-stack.0, 0,
define void @darwin_c_sub64_stack_args(i64 %a0, i64 %a1, i64 %a2, i64 %a3,
                                       i64 %a4, i64 %a5, i64 %a6, i64 %a7,
                                       i8 %b0, i8 %b1, ptr addrspace(1) %p) "frame-pointer"="all" gc "cangjie" {
entry:
  %buf = alloca [64 x i8], align 16
  %pbuf = getelementptr i8, ptr %buf, i64 8
  %sc = call cangjiegccc token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(i64 5, i32 0, ptr elementtype(void ()) @CJ_MCC_StackCheck, i32 0, i32 0)
  store volatile i8 %b0, ptr %buf
  store volatile i8 %b1, ptr %buf
  store volatile ptr addrspace(1) %p, ptr %pbuf
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}
