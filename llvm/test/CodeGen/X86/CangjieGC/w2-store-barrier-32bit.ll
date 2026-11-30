; REQUIRES: x86-registered-target, aarch64-registered-target
; RUN: llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -verify-machineinstrs -print-after=cj-barrier-lowering -o /dev/null < %s 2>&1 | FileCheck %s --check-prefix=IR
; RUN: llc --cangjie-pipeline -mtriple=aarch64-unknown-linux-gnu -verify-machineinstrs -print-after=cj-barrier-lowering -o /dev/null < %s 2>&1 | FileCheck %s --check-prefix=IR
; RUN: llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -verify-machineinstrs -o - < %s | FileCheck %s --check-prefix=X86
; RUN: llc --cangjie-pipeline -mtriple=aarch64-unknown-linux-gnu -verify-machineinstrs -o - < %s | FileCheck %s --check-prefix=A64
;
; Little-endian storeBarrierFast tests the low 16-bit colored slot against
; StoreBadMask (offset +32) in i32: zext i16->i32 + load i32 + and i32.

; IR-LABEL: define void @store_32bit_mask(
; IR: storeFast:
; IR: [[LOW:%.*]] = load i16, i16 addrspace(1)*
; IR: %cj.store.prev.low = zext i16 [[LOW]] to i32
; IR: [[BADADDR:%.*]] = getelementptr i8, i8* %cj.gcdata, i64 32
; IR: [[BADPTR:%.*]] = bitcast i8* [[BADADDR]] to i32*
; IR: %cj.storebadmask = load i32, i32* [[BADPTR]]
; IR: %cj.store.bad = and i32 %cj.store.prev.low, %cj.storebadmask
; IR: icmp eq i32 %cj.store.bad, 0

; X86-LABEL: store_32bit_mask:
; X86: movzwl (
; X86: testl {{%e[a-z0-9]+}}, 32(

; A64-LABEL: store_32bit_mask:
; A64: ldrh {{w[0-9]+}}, [
; A64: ldr {{w[0-9]+}}, [{{x[0-9]+}}, #32]
; A64: tst {{w[0-9]+}}, {{w[0-9]+}}

define void @store_32bit_mask(i8 addrspace(1)* %val, i8 addrspace(1)* %obj,
                              i8 addrspace(1)* addrspace(1)* %slot) gc "cangjie" {
entry:
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %val, i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %slot, i32 1)
  ret void
}

declare void @llvm.cj.gcwrite.ref(i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...)
