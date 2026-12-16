; Copyright (c) Huawei Technologies Co., Ltd. 2026. All rights reserved.
; This source file is part of the Cangjie project, licensed under Apache-2.0
; with Runtime Library Exception.

; See https://cangjie-lang.cn/pages/LICENSE for license information.

; RUN: opt -passes='cj-rewrite-statepoint<O2>,verify,verify<safepoint-ir>' -S < %s | FileCheck %s

; Pointer array elements use the target ABI pointer size as their stride. On
; arm32 the two reference slots are at offsets 0 and 4, not 0 and 8.

target datalayout = "e-m:e-p:32:32-Fi8-i64:64-v64:64-v128:64-a:0:32-n32-S64"
target triple = "armv7-unknown-linux-gnueabihf"

%rec = type { [2 x ptr addrspace(1)] }

; A safepoint before the alloca forces the pass to insert its own initializer.
declare void @entry_safepoint()
declare void @sink(ptr addrspace(1))
declare void @llvm.memset.p0.i64(ptr writeonly, i8, i64, i1 immarg)

; CHECK-LABEL: define void @drop_pointer_array_slots_arm32
; CHECK:         [[OBJ:%.*]] = alloca %rec
; CHECK-NOT:     call void @llvm.memset
; CHECK:         store ptr addrspace(1) null, ptr %slot0, align 4
; CHECK:         store ptr addrspace(1) null, ptr %slot1, align 4

define void @drop_pointer_array_slots_arm32(i1 %cond) gc "cangjie" {
entry:
  call void @entry_safepoint()
  %obj = alloca %rec, align 4
  %slot0 = getelementptr inbounds %rec, ptr %obj, i32 0, i32 0, i32 0
  store ptr addrspace(1) null, ptr %slot0, align 4
  %slot1 = getelementptr inbounds %rec, ptr %obj, i32 0, i32 0, i32 1
  store ptr addrspace(1) null, ptr %slot1, align 4
  %phi = select i1 %cond, ptr %obj, ptr %obj
  %cast = addrspacecast ptr %phi to ptr addrspace(1)
  call void @sink(ptr addrspace(1) %cast)
  ret void
}

; CHECK-LABEL: define void @keep_pointer_array_missing_slot_arm32
; CHECK:         [[OBJ:%.*]] = alloca %rec
; CHECK:         call void @llvm.memset.p0.i64(ptr align 8 {{.*}}, i8 0, i64 8, i1 false)
; CHECK:         store ptr addrspace(1) null, ptr %slot0, align 4

define void @keep_pointer_array_missing_slot_arm32(i1 %cond) gc "cangjie" {
entry:
  call void @entry_safepoint()
  %obj = alloca %rec, align 4
  %slot0 = getelementptr inbounds %rec, ptr %obj, i32 0, i32 0, i32 0
  store ptr addrspace(1) null, ptr %slot0, align 4
  %phi = select i1 %cond, ptr %obj, ptr %obj
  %cast = addrspacecast ptr %phi to ptr addrspace(1)
  call void @sink(ptr addrspace(1) %cast)
  ret void
}
