; RUN: opt -passes='default<O2>' -S %s | FileCheck %s
; RUN: opt -passes=gvn -S %s | FileCheck %s --check-prefix=GVN
; RUN: opt -passes='loop-mssa(licm)' -S %s | FileCheck %s --check-prefix=LICM
; RUN: opt -passes=dse -S %s | FileCheck %s --check-prefix=DSE

; Cangjie reference atomics order all memory, not just their own operands. An
; atomic load must stay inside a spin loop, plain loads must not be forwarded
; across an acquire, and plain stores must not be removed across a release.

target triple = "x86_64-unknown-linux-gnu"

; Visible to other threads, and distinct from every operand of the atomics.
@data = external global i64

declare ptr addrspace(1) @llvm.cj.atomic.load(ptr addrspace(1), ptr addrspace(1), i32)
declare void @llvm.cj.atomic.store(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), i32)
declare ptr addrspace(1) @llvm.cj.atomic.swap(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), i32)
declare i1 @llvm.cj.atomic.compare.swap(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), i32, i32)

define i64 @spin_load(ptr addrspace(1) noalias %obj, ptr addrspace(1) noalias %flag) gc "cangjie" {
; CHECK-LABEL: @spin_load(
; CHECK: [[LOOP:.*]]:{{.*}}preds
; CHECK-NEXT: %r = {{.*}}call ptr addrspace(1) @llvm.cj.atomic.load(
; CHECK: br i1 %z, label %[[LOOP]],
; LICM-LABEL: @spin_load(
; LICM: loop:
; LICM-NEXT: %r = call ptr addrspace(1) @llvm.cj.atomic.load(
entry:
  br label %loop
loop:
  %r = call ptr addrspace(1) @llvm.cj.atomic.load(ptr addrspace(1) %obj, ptr addrspace(1) %flag, i32 5)
  %z = icmp eq ptr addrspace(1) %r, null
  br i1 %z, label %loop, label %done
done:
  %v = load i64, ptr @data
  ret i64 %v
}

define i64 @acquire_load(ptr addrspace(1) noalias %obj, ptr addrspace(1) noalias %flag) gc "cangjie" {
; CHECK-LABEL: @acquire_load(
; CHECK: load i64, ptr @data
; CHECK: @llvm.cj.atomic.load(
; CHECK: load i64, ptr @data
; CHECK: ret i64
; GVN-LABEL: @acquire_load(
; GVN: @llvm.cj.atomic.load(
; GVN-NEXT: load i64, ptr @data
  %old = load i64, ptr @data
  %r = call ptr addrspace(1) @llvm.cj.atomic.load(ptr addrspace(1) %obj, ptr addrspace(1) %flag, i32 5)
  %new = load i64, ptr @data
  %nn = icmp ne ptr addrspace(1) %r, null
  %d = sub i64 %new, %old
  %s = select i1 %nn, i64 %d, i64 -1
  ret i64 %s
}

define i64 @acquire_cas(ptr addrspace(1) noalias %a, ptr addrspace(1) noalias %b, ptr addrspace(1) noalias %obj) gc "cangjie" {
; CHECK-LABEL: @acquire_cas(
; CHECK: load i64, ptr @data
; CHECK: @llvm.cj.atomic.compare.swap(
; CHECK: load i64, ptr @data
; CHECK: ret i64 %
; GVN-LABEL: @acquire_cas(
; GVN: @llvm.cj.atomic.compare.swap(
; GVN-NEXT: load i64, ptr @data
  %old = load i64, ptr @data
  %f = getelementptr i8, ptr addrspace(1) %obj, i64 8
  %r = call i1 @llvm.cj.atomic.compare.swap(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 5, i32 5)
  %new = load i64, ptr @data
  %d = sub i64 %new, %old
  ret i64 %d
}

define i64 @acquire_swap(ptr addrspace(1) noalias %a, ptr addrspace(1) noalias %obj) gc "cangjie" {
; CHECK-LABEL: @acquire_swap(
; CHECK: load i64, ptr @data
; CHECK: @llvm.cj.atomic.swap(
; CHECK: load i64, ptr @data
; CHECK: ret i64 %
; GVN-LABEL: @acquire_swap(
; GVN: @llvm.cj.atomic.swap(
; GVN-NEXT: load i64, ptr @data
  %old = load i64, ptr @data
  %f = getelementptr i8, ptr addrspace(1) %obj, i64 8
  %r = call ptr addrspace(1) @llvm.cj.atomic.swap(ptr addrspace(1) %a, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 5)
  %new = load i64, ptr @data
  %d = sub i64 %new, %old
  ret i64 %d
}

define void @release_store(ptr addrspace(1) noalias %v, ptr addrspace(1) noalias %obj) gc "cangjie" {
; CHECK-LABEL: @release_store(
; CHECK: store i64 42, ptr @data
; CHECK: @llvm.cj.atomic.store(
; CHECK: store i64 43, ptr @data
; DSE-LABEL: @release_store(
; DSE: store i64 42, ptr @data
; DSE: @llvm.cj.atomic.store(
; DSE: store i64 43, ptr @data
  store i64 42, ptr @data
  %f = getelementptr i8, ptr addrspace(1) %obj, i64 8
  call void @llvm.cj.atomic.store(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 5)
  store i64 43, ptr @data
  ret void
}
