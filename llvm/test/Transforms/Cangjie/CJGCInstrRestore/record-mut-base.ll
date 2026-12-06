; RUN: opt -passes='cj-gcinstr-replace,verify' -S %s | FileCheck %s --check-prefix=REPLACE
; RUN: opt -passes='function(cj-gcinstr-replace),always-inline,function(cj-gcinstr-restore),verify' -S %s | FileCheck %s --check-prefix=RESTORE
; RUN: opt -mtriple=aarch64-linux-android -passes='function(cj-gcinstr-replace),always-inline,function(cj-gcinstr-restore),verify' -S %s | FileCheck %s --check-prefix=RESTORE
; RUN: opt -mtriple=aarch64-unknown-linux-gnu -passes='function(cj-gcinstr-replace),always-inline,function(cj-gcinstr-restore),verify' -S %s | FileCheck %s --check-prefix=AARCH64

target triple = "x86_64-unknown-linux-gnu"
target datalayout = "e-p:64:64-p1:64:64"

%Record = type { i64, ptr addrspace(1) }
@gRec = global %Record zeroinitializer
@gAlias = internal alias %Record, ptr @gRec
@gTag = external global %Record

declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))
declare void @llvm.cj.gcwrite.ref(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...)

define ptr addrspace(1) @mutate(ptr addrspace(1) %this, ptr addrspace(1) %this$BP, ptr addrspace(1) %new) alwaysinline "record_mut" gc "cangjie" {
; REPLACE-LABEL: define ptr addrspace(1) @mutate(
; REPLACE: call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %"this$BP", ptr addrspace(1) %field)
; REPLACE-NEXT: call void {{.*}}@llvm.cj.gcwrite.ref(ptr addrspace(1) %new, ptr addrspace(1) %"this$BP", ptr addrspace(1) %field, i32 2)
; RESTORE-LABEL: define ptr addrspace(1) @mutate(
; RESTORE: call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %"this$BP", ptr addrspace(1) %field)
; RESTORE-NEXT: call void {{.*}}@llvm.cj.gcwrite.ref(ptr addrspace(1) %new, ptr addrspace(1) %"this$BP", ptr addrspace(1) %field, i32 2)
  %field = getelementptr inbounds %Record, ptr addrspace(1) %this, i64 0, i32 1
  %old = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %this$BP, ptr addrspace(1) %field)
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %new, ptr addrspace(1) %this$BP, ptr addrspace(1) %field, i32 2)
  ret ptr addrspace(1) %old
}

define void @mutate_sret(ptr sret(%Record) %out, ptr addrspace(1) %this, ptr addrspace(1) %this$BP) "record_mut" gc "cangjie" {
; REPLACE-LABEL: define void @mutate_sret(
; REPLACE: call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %"this$BP", ptr addrspace(1) %field)
; REPLACE-NEXT: call void {{.*}}@llvm.cj.gcwrite.ref(ptr addrspace(1) null, ptr addrspace(1) %"this$BP", ptr addrspace(1) %field)
; RESTORE-LABEL: define void @mutate_sret(
; RESTORE: call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %"this$BP", ptr addrspace(1) %field)
; RESTORE-NEXT: call void {{.*}}@llvm.cj.gcwrite.ref(ptr addrspace(1) null, ptr addrspace(1) %"this$BP", ptr addrspace(1) %field)
  %field = getelementptr inbounds %Record, ptr addrspace(1) %this, i64 0, i32 1
  %old = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %this$BP, ptr addrspace(1) %field)
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) null, ptr addrspace(1) %this$BP, ptr addrspace(1) %field)
  %out.field = getelementptr inbounds %Record, ptr %out, i64 0, i32 1
  store ptr addrspace(1) %old, ptr %out.field
  ret void
}

define ptr addrspace(1) @inline_global(ptr addrspace(1) %new) gc "cangjie" {
; RESTORE-LABEL: define ptr addrspace(1) @inline_global(
; RESTORE: call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) inttoptr (i64 1 to ptr addrspace(1)), ptr addrspace(1) getelementptr {{.*}}@gRec
; RESTORE-NEXT: call void {{.*}}@llvm.cj.gcwrite.ref(ptr addrspace(1) %new, ptr addrspace(1) inttoptr (i64 1 to ptr addrspace(1)), ptr addrspace(1) getelementptr {{.*}}@gRec
  %old = call ptr addrspace(1) @mutate(ptr addrspace(1) addrspacecast (ptr @gRec to ptr addrspace(1)), ptr addrspace(1) inttoptr (i64 1 to ptr addrspace(1)), ptr addrspace(1) %new)
  ret ptr addrspace(1) %old
}

define ptr addrspace(1) @caller_non_receiver_bp(ptr addrspace(1) %other, ptr addrspace(1) %other$BP, ptr addrspace(1) %new) gc "cangjie" {
; RESTORE-LABEL: define ptr addrspace(1) @caller_non_receiver_bp(
; RESTORE: call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %"other$BP", ptr addrspace(1) %field.i)
; RESTORE-NEXT: call void {{.*}}@llvm.cj.gcwrite.ref(ptr addrspace(1) %new, ptr addrspace(1) %"other$BP", ptr addrspace(1) %field.i, i32 2)
  %old = call ptr addrspace(1) @mutate(ptr addrspace(1) %other, ptr addrspace(1) %other$BP, ptr addrspace(1) %new)
  ret ptr addrspace(1) %old
}

define ptr addrspace(1) @global_field(ptr addrspace(1) %new) gc "cangjie" {
; REPLACE-LABEL: define ptr addrspace(1) @global_field(
; REPLACE: load ptr addrspace(1), ptr addrspace(1) getelementptr {{.*}}@gRec{{.*}}!GC_Read_Ref_IID
; REPLACE-NEXT: store ptr addrspace(1) %new, ptr addrspace(1) getelementptr {{.*}}@gRec{{.*}}!GC_Write_Ref_IID
; RESTORE-LABEL: define ptr addrspace(1) @global_field(
; RESTORE: call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) inttoptr (i64 1 to ptr addrspace(1)), ptr addrspace(1) getelementptr {{.*}}@gRec
; RESTORE-NEXT: call void {{.*}}@llvm.cj.gcwrite.ref(ptr addrspace(1) %new, ptr addrspace(1) inttoptr (i64 1 to ptr addrspace(1)), ptr addrspace(1) getelementptr {{.*}}@gRec
  %old = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) inttoptr (i64 1 to ptr addrspace(1)), ptr addrspace(1) getelementptr inbounds (%Record, ptr addrspace(1) addrspacecast (ptr @gRec to ptr addrspace(1)), i64 0, i32 1))
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %new, ptr addrspace(1) inttoptr (i64 1 to ptr addrspace(1)), ptr addrspace(1) getelementptr inbounds (%Record, ptr addrspace(1) addrspacecast (ptr @gRec to ptr addrspace(1)), i64 0, i32 1))
  ret ptr addrspace(1) %old
}

define ptr addrspace(1) @mixed(i1 %heap, i1 %stack, ptr addrspace(1) %box, ptr addrspace(1) %new) gc "cangjie" {
; REPLACE-LABEL: define ptr addrspace(1) @mixed(
; REPLACE: load ptr addrspace(1), ptr addrspace(1) %field{{.*}}!GC_Read_Ref_IID
; REPLACE-NEXT: store ptr addrspace(1) %new, ptr addrspace(1) %field{{.*}}!GC_Write_Ref_IID
; REPLACE-NEXT: call void {{.*}}@llvm.cj.gcwrite.ref(ptr addrspace(1) %new, ptr addrspace(1) %wrong.base, ptr addrspace(1) %field)
; RESTORE-LABEL: define ptr addrspace(1) @mixed(
; RESTORE: %[[PHI:[0-9]+]] = phi ptr addrspace(1) [ %box, %entry ], [ inttoptr (i64 1 to ptr addrspace(1)), %global ]
; RESTORE: %[[SELECT:[0-9]+]] = select i1 %stack, ptr addrspace(1) null, ptr addrspace(1) %[[PHI]]
; RESTORE: call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %[[SELECT]], ptr addrspace(1) %field)
; RESTORE-NEXT: call void {{.*}}@llvm.cj.gcwrite.ref(ptr addrspace(1) %new, ptr addrspace(1) %[[SELECT]], ptr addrspace(1) %field)
entry:
  %local = alloca %Record
  %local.as1 = addrspacecast ptr %local to ptr addrspace(1)
  br i1 %heap, label %merge, label %global

global:
  br label %merge

merge:
  %record = phi ptr addrspace(1) [ %box, %entry ], [ addrspacecast (ptr @gRec to ptr addrspace(1)), %global ]
  %base.phi = phi ptr addrspace(1) [ inttoptr (i64 1 to ptr addrspace(1)), %global ], [ %box, %entry ]
  %receiver = select i1 %stack, ptr addrspace(1) %local.as1, ptr addrspace(1) %record
  %base = select i1 %stack, ptr addrspace(1) null, ptr addrspace(1) %base.phi
  %wrong.base = select i1 %stack, ptr addrspace(1) %box, ptr addrspace(1) %base.phi
  %field = getelementptr inbounds %Record, ptr addrspace(1) %receiver, i64 0, i32 1
  %old = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %base, ptr addrspace(1) %field)
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %new, ptr addrspace(1) %base, ptr addrspace(1) %field)
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %new, ptr addrspace(1) %wrong.base, ptr addrspace(1) %field)
  ret ptr addrspace(1) %old
}

define ptr addrspace(1) @loop(ptr addrspace(1) %box, i1 %global, i1 %again) gc "cangjie" {
; REPLACE-LABEL: define ptr addrspace(1) @loop(
; REPLACE: load ptr addrspace(1), ptr addrspace(1) %field{{.*}}!GC_Read_Ref_IID
; RESTORE-LABEL: define ptr addrspace(1) @loop(
; RESTORE: %[[LOOPBASE:[0-9]+]] = phi ptr addrspace(1) [ %box, %entry ], [ %[[NEXTBASE:[0-9]+]], %loop ]
; RESTORE: %[[NEXTBASE]] = select i1 %global, ptr addrspace(1) inttoptr (i64 1 to ptr addrspace(1)), ptr addrspace(1) %[[LOOPBASE]]
; RESTORE: call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %[[NEXTBASE]], ptr addrspace(1) %field)
entry:
  br label %loop

loop:
  %record = phi ptr addrspace(1) [ %box, %entry ], [ %next, %loop ]
  %base = phi ptr addrspace(1) [ %box, %entry ], [ %next.base, %loop ]
  %next = select i1 %global, ptr addrspace(1) addrspacecast (ptr @gRec to ptr addrspace(1)), ptr addrspace(1) %record
  %next.base = select i1 %global, ptr addrspace(1) inttoptr (i64 1 to ptr addrspace(1)), ptr addrspace(1) %base
  %field = getelementptr inbounds %Record, ptr addrspace(1) %next, i64 0, i32 1
  %old = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %next.base, ptr addrspace(1) %field)
  br i1 %again, label %loop, label %exit

exit:
  ret ptr addrspace(1) %old
}

define ptr addrspace(1) @custom_base(ptr addrspace(1) %this, ptr addrspace(1) %custom, ptr addrspace(1) %new) gc "cangjie" {
; REPLACE-LABEL: define ptr addrspace(1) @custom_base(
; REPLACE: %old = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %custom, ptr addrspace(1) %field)
; REPLACE-NEXT: call void {{.*}}@llvm.cj.gcwrite.ref(ptr addrspace(1) %new, ptr addrspace(1) %custom, ptr addrspace(1) %field)
  %field = getelementptr inbounds %Record, ptr addrspace(1) %this, i64 0, i32 1
  %old = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %custom, ptr addrspace(1) %field)
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %new, ptr addrspace(1) %custom, ptr addrspace(1) %field)
  ret ptr addrspace(1) %old
}

define ptr addrspace(1) @tagged_global(ptr addrspace(1) %new) gc "cangjie" {
; AARCH64-LABEL: define ptr addrspace(1) @tagged_global(
; AARCH64: call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) null, ptr addrspace(1) %field.i)
; AARCH64-NEXT: call void {{.*}}@llvm.cj.gcwrite.ref(ptr addrspace(1) %new, ptr addrspace(1) null, ptr addrspace(1) %field.i, i32 2)
  %addr = ptrtoint ptr @gTag to i64
  %tagged = or i64 %addr, -9223372036854775808
  %receiver = inttoptr i64 %tagged to ptr addrspace(1)
  %old = call ptr addrspace(1) @mutate(ptr addrspace(1) %receiver, ptr addrspace(1) null, ptr addrspace(1) %new)
  ret ptr addrspace(1) %old
}

define ptr addrspace(1) @deep_global(i64 %offset, ptr addrspace(1) %new) gc "cangjie" {
; REPLACE-LABEL: define ptr addrspace(1) @deep_global(
; REPLACE: store ptr addrspace(1) %new, ptr addrspace(1) %field{{.*}}!GC_Write_Ref_IID
; RESTORE-LABEL: define ptr addrspace(1) @deep_global(
; RESTORE: call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) inttoptr (i64 1 to ptr addrspace(1)), ptr addrspace(1) %field)
; RESTORE-NEXT: call void {{.*}}@llvm.cj.gcwrite.ref(ptr addrspace(1) %new, ptr addrspace(1) inttoptr (i64 1 to ptr addrspace(1)), ptr addrspace(1) %field)
; AARCH64-LABEL: define ptr addrspace(1) @deep_global(
; AARCH64: call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) null, ptr addrspace(1) %field)
  %p1 = getelementptr i8, ptr @gAlias, i64 %offset
  %p2 = getelementptr i8, ptr %p1, i64 1
  %p3 = getelementptr i8, ptr %p2, i64 1
  %p4 = addrspacecast ptr %p3 to ptr addrspace(1)
  %p5 = getelementptr i8, ptr addrspace(1) %p4, i64 1
  %p6 = getelementptr i8, ptr addrspace(1) %p5, i64 1
  %p7 = getelementptr i8, ptr addrspace(1) %p6, i64 1
  %p8 = getelementptr i8, ptr addrspace(1) %p7, i64 1
  %field = getelementptr i8, ptr addrspace(1) %p8, i64 1
  %old = load ptr addrspace(1), ptr addrspace(1) %field
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %new, ptr addrspace(1) inttoptr (i64 1 to ptr addrspace(1)), ptr addrspace(1) %field)
  ret ptr addrspace(1) %old
}

define ptr addrspace(1) @plain_mutate(ptr addrspace(1) %this, ptr addrspace(1) %this$BP) "record_mut" gc "cangjie" {
; RESTORE-LABEL: define ptr addrspace(1) @plain_mutate(
; RESTORE: call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %"this$BP", ptr addrspace(1) %field)
  %field = getelementptr %Record, ptr addrspace(1) %this, i64 0, i32 1
  %old = load ptr addrspace(1), ptr addrspace(1) %field
  ret ptr addrspace(1) %old
}

define ptr addrspace(1) @raw_this(ptr %this, ptr addrspace(1) %this$BP) "record_mut" gc "cangjie" {
; RESTORE-LABEL: define ptr addrspace(1) @raw_this(
; RESTORE: %field = getelementptr
; RESTORE: [[BASE:%.*]] = addrspacecast ptr %this to ptr addrspace(1)
; RESTORE-NEXT: call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) [[BASE]], ptr addrspace(1) %field)
  %receiver = addrspacecast ptr %this to ptr addrspace(1)
  %field = getelementptr %Record, ptr addrspace(1) %receiver, i64 0, i32 1
  %old = load ptr addrspace(1), ptr addrspace(1) %field
  ret ptr addrspace(1) %old
}

define ptr addrspace(1) @raw_companion(ptr addrspace(1) %this, ptr %this$BP) "record_mut" gc "cangjie" {
; RESTORE-LABEL: define ptr addrspace(1) @raw_companion(
; RESTORE: call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %this, ptr addrspace(1) %field)
  %field = getelementptr %Record, ptr addrspace(1) %this, i64 0, i32 1
  %old = load ptr addrspace(1), ptr addrspace(1) %field
  ret ptr addrspace(1) %old
}
