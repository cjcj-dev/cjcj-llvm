; RUN: opt -S -passes=instcombine %s | FileCheck %s

; Cangjie write intrinsics must count as writes when InstCombine decides whether
; an alloca can be removed. If they do not, the alloca looks read-only and its
; loads become undef, which leaves garbage in fields that the GC scans.

declare void @llvm.cj.memset.p0(ptr, i8, i64, i1)
declare void @llvm.cj.gcwrite.ref(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...)

define ptr addrspace(1) @memset_then_load() gc "cangjie" {
; CHECK-LABEL: define ptr addrspace(1) @memset_then_load(
; CHECK-NEXT:    [[SLOT:%.*]] = alloca ptr addrspace(1), align 8
; CHECK-NEXT:    call void @llvm.cj.memset.p0(ptr{{.*}} [[SLOT]], i8 0, i64 8, i1 false)
; CHECK-NEXT:    [[VAL:%.*]] = load ptr addrspace(1), ptr [[SLOT]], align 8
; CHECK-NEXT:    ret ptr addrspace(1) [[VAL]]
;
  %slot = alloca ptr addrspace(1), align 8
  call void @llvm.cj.memset.p0(ptr %slot, i8 0, i64 8, i1 false)
  %val = load ptr addrspace(1), ptr %slot, align 8
  ret ptr addrspace(1) %val
}

; The shape of a zeroed Option<(String, String)>.None: only the payload is read,
; through a field address.
define ptr addrspace(1) @memset_then_load_field() gc "cangjie" {
; CHECK-LABEL: define ptr addrspace(1) @memset_then_load_field(
; CHECK-NEXT:    [[SLOT:%.*]] = alloca [40 x i8], align 8
; CHECK-NEXT:    call void @llvm.cj.memset.p0(ptr{{.*}} [[SLOT]], i8 0, i64 40, i1 false)
; CHECK-NEXT:    [[FIELD:%.*]] = getelementptr inbounds nuw i8, ptr [[SLOT]], i64 24
; CHECK-NEXT:    [[VAL:%.*]] = load ptr addrspace(1), ptr [[FIELD]], align 8
; CHECK-NEXT:    ret ptr addrspace(1) [[VAL]]
;
  %slot = alloca [40 x i8], align 8
  call void @llvm.cj.memset.p0(ptr %slot, i8 0, i64 40, i1 false)
  %field = getelementptr inbounds nuw i8, ptr %slot, i64 24
  %val = load ptr addrspace(1), ptr %field, align 8
  ret ptr addrspace(1) %val
}

; The result must not depend on which use is visited first.
define ptr addrspace(1) @load_in_loop_before_memset(i1 %c) gc "cangjie" {
; CHECK-LABEL: define ptr addrspace(1) @load_in_loop_before_memset(
; CHECK:         alloca ptr addrspace(1), align 8
; CHECK:         load ptr addrspace(1), ptr
; CHECK:         call void @llvm.cj.memset.p0(
; CHECK-NOT:     undef
; CHECK:         ret ptr addrspace(1)
;
entry:
  %slot = alloca ptr addrspace(1), align 8
  br label %loop

loop:
  %val = load ptr addrspace(1), ptr %slot, align 8
  call void @llvm.cj.memset.p0(ptr %slot, i8 0, i64 8, i1 false)
  br i1 %c, label %loop, label %exit

exit:
  ret ptr addrspace(1) %val
}

; Nothing reads the slot, so it can still be removed.
define void @memset_only() gc "cangjie" {
; CHECK-LABEL: define void @memset_only(
; CHECK-NEXT:    ret void
;
  %slot = alloca ptr addrspace(1), align 8
  call void @llvm.cj.memset.p0(ptr %slot, i8 0, i64 8, i1 false)
  ret void
}

; As with llvm.memset, a volatile write is not removable.
define void @volatile_memset_only() gc "cangjie" {
; CHECK-LABEL: define void @volatile_memset_only(
; CHECK-NEXT:    [[SLOT:%.*]] = alloca ptr addrspace(1), align 8
; CHECK-NEXT:    call void @llvm.cj.memset.p0(ptr{{.*}} [[SLOT]], i8 0, i64 8, i1 true)
; CHECK-NEXT:    ret void
;
  %slot = alloca ptr addrspace(1), align 8
  call void @llvm.cj.memset.p0(ptr %slot, i8 0, i64 8, i1 true)
  ret void
}

define ptr addrspace(1) @gcwrite_then_load(ptr addrspace(1) %ref) gc "cangjie" {
; CHECK-LABEL: define ptr addrspace(1) @gcwrite_then_load(
; CHECK:         alloca [2 x ptr addrspace(1)], align 8
; CHECK:         call void {{.*}}@llvm.cj.gcwrite.ref(ptr addrspace(1) %ref,
; CHECK:         [[VAL:%.*]] = load ptr addrspace(1), ptr
; CHECK-NEXT:    ret ptr addrspace(1) [[VAL]]
;
  %slot = alloca [2 x ptr addrspace(1)], align 8
  %base = addrspacecast ptr %slot to ptr addrspace(1)
  %field = getelementptr inbounds nuw i8, ptr addrspace(1) %base, i64 8
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %ref, ptr addrspace(1) %base, ptr addrspace(1) %field)
  %val = load ptr addrspace(1), ptr addrspace(1) %field, align 8
  ret ptr addrspace(1) %val
}

define void @gcwrite_only(ptr addrspace(1) %ref) gc "cangjie" {
; CHECK-LABEL: define void @gcwrite_only(
; CHECK-NEXT:    ret void
;
  %slot = alloca [2 x ptr addrspace(1)], align 8
  %base = addrspacecast ptr %slot to ptr addrspace(1)
  %field = getelementptr inbounds nuw i8, ptr addrspace(1) %base, i64 8
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %ref, ptr addrspace(1) %base, ptr addrspace(1) %field)
  ret void
}
