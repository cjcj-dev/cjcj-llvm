; RUN: opt -passes=cj-generic-intrinsic-opt -S %s | FileCheck %s
; RUN: sed 's/getelementptr i8, ptr addrspace(1) %box/getelementptr i32, ptr addrspace(1) %box/' %s > %t
; RUN: opt -passes=cj-generic-intrinsic-opt -S %t | FileCheck %s --check-prefix=SCALED
; SCALED: call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %box, ptr addrspace(1) %b)
target triple = "wasm32-unknown-wasi"
target datalayout = "e-p:32:32-p1:32:32"
; CHECK-LABEL: define ptr addrspace(1) @read(
; CHECK: [[SMALL:%.*]] = sext i16 %field to i32
; CHECK: [[WIDE:%.*]] = trunc i64 %from to i32
; CHECK: [[SUM:%.*]] = add i32 [[SMALL]], [[WIDE]]
; CHECK: [[OFF:%.*]] = sub i32 [[SUM]], 8
; CHECK: [[PTR:%.*]] = getelementptr i8, ptr addrspace(1) %src, i32 [[OFF]]
; CHECK: call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %src, ptr addrspace(1) [[PTR]])
define ptr addrspace(1) @read(ptr addrspace(1) noalias %src, ptr addrspace(1) noalias %box, ptr %sizeptr, i64 %from, i16 %field) {
  %size = load i32, ptr %sizeptr
  %a = getelementptr i8, ptr addrspace(1) %src, i64 %from
  call void @llvm.cj.gcread.generic(ptr addrspace(1) %box, ptr addrspace(1) %src, ptr addrspace(1) %a, i32 %size)
  %b = getelementptr i8, ptr addrspace(1) %box, i16 %field
  %v = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %box, ptr addrspace(1) %b)
  ret ptr addrspace(1) %v
}
declare void @llvm.cj.gcread.generic(ptr addrspace(1) noalias nocapture writeonly, ptr addrspace(1) nocapture readonly, ptr addrspace(1) nocapture readonly, i32) argmemonly
declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) nocapture, ptr addrspace(1) nocapture) readonly
