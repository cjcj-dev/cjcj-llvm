; RUN: opt -passes=cj-pea -cj-disable-partial-ea -S < %s | FileCheck %s --check-prefixes=CHECK,STACK
; RUN: opt -passes=cj-pea -S < %s | FileCheck %s --check-prefixes=CHECK,STACK

target datalayout = "e-m:e-p:64:64-p1:64:64-i64:64-n8:16:32:64-S128"

%TypeInfo = type { i8*, i8, i8, i16, i32, i8*, i32, i8, i8, i16, i32*, i8*, i8*, i8*, %TypeInfo*, i8*, i8*, i8* }
%Big = type { i64 }
%ArrayBase = type { i64 }
%RawArray.Big = type { %ArrayBase, [0 x i8 addrspace(1)*] }

@Big.ti = external global %TypeInfo, !RelatedType !0
@RawArray.Big.ti = external global %TypeInfo, !RelatedType !1

declare i8 addrspace(1)* @CJ_MCC_NewObject(i8*, i32)
declare i8 addrspace(1)* @CJ_MCC_NewObjArray(i8*, i64, i64)
declare void @llvm.cj.gcwrite.ref(i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...)
declare i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*)

; A RawArray larger than 64 KiB is never stack-allocated, so it must be treated
; as escaped; an object stored into it must stay on the heap as well.
; CHECK-LABEL: define i64 @store_into_large_array_gt64k(
; CHECK-NOT: alloca
; CHECK: %array = call {{.*}} @CJ_MCC_NewObjArray({{.*}}i64 100000,
; CHECK-NOT: alloca
; CHECK: %big = call {{.*}} @CJ_MCC_NewObject(
; CHECK-NOT: alloca
; CHECK: @llvm.cj.gcwrite.ref(i8 addrspace(1)* %big, i8 addrspace(1)* %array,
; CHECK-NOT: alloca
; CHECK: ret i64
; CHECK-NEXT: }
define i64 @store_into_large_array_gt64k() gc "cangjie" {
entry:
  %array = call i8 addrspace(1)* @CJ_MCC_NewObjArray(i8* bitcast (%TypeInfo* @RawArray.Big.ti to i8*), i64 100000, i64 poison)
  %big = call i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Big.ti to i8*), i32 16)
  %field = getelementptr inbounds i8, i8 addrspace(1)* %big, i64 8
  %i1 = bitcast i8 addrspace(1)* %field to i64 addrspace(1)*
  store i64 10, i64 addrspace(1)* %i1, align 8
  %payload = getelementptr inbounds i8, i8 addrspace(1)* %array, i64 8
  %elements = bitcast i8 addrspace(1)* %payload to %RawArray.Big addrspace(1)*
  %slot = getelementptr inbounds %RawArray.Big, %RawArray.Big addrspace(1)* %elements, i64 0, i32 1, i64 10
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %big, i8 addrspace(1)* %array, i8 addrspace(1)* addrspace(1)* %slot, i32 0)
  %value = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %array, i8 addrspace(1)* addrspace(1)* %slot)
  %read.field = getelementptr inbounds i8, i8 addrspace(1)* %value, i64 8
  %read.i1 = bitcast i8 addrspace(1)* %read.field to i64 addrspace(1)*
  %result = load i64, i64 addrspace(1)* %read.i1, align 8
  ret i64 %result
}

; Same shape as BenchmarkCreateObject_S8: a depth-0 object fills the array in an
; init loop, then depth-1 objects overwrite the slots.
; CHECK-LABEL: define i64 @store_into_large_array_with_loop_overwrite(
; CHECK-NOT: alloca
; CHECK: %array = call {{.*}} @CJ_MCC_NewObjArray({{.*}}i64 100000001,
; CHECK-NOT: alloca
; CHECK: %b0 = call {{.*}} @CJ_MCC_NewObject(
; CHECK-NOT: alloca
; CHECK: @llvm.cj.gcwrite.ref(i8 addrspace(1)* %b0, i8 addrspace(1)* %array,
; CHECK-NOT: alloca
; CHECK: %bi = call {{.*}} @CJ_MCC_NewObject(
; CHECK-NOT: alloca
; CHECK: @llvm.cj.gcwrite.ref(i8 addrspace(1)* %bi, i8 addrspace(1)* %array,
; CHECK-NOT: alloca
; CHECK: ret i64
; CHECK-NEXT: }
define i64 @store_into_large_array_with_loop_overwrite() gc "cangjie" {
entry:
  %array = call i8 addrspace(1)* @CJ_MCC_NewObjArray(i8* bitcast (%TypeInfo* @RawArray.Big.ti to i8*), i64 100000001, i64 poison)
  %b0 = call i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Big.ti to i8*), i32 16)
  %b0.field = getelementptr inbounds i8, i8 addrspace(1)* %b0, i64 8
  %b0.i1 = bitcast i8 addrspace(1)* %b0.field to i64 addrspace(1)*
  store i64 0, i64 addrspace(1)* %b0.i1, align 8
  %payload = getelementptr inbounds i8, i8 addrspace(1)* %array, i64 8
  %elements = bitcast i8 addrspace(1)* %payload to %RawArray.Big addrspace(1)*
  br label %init

init:
  %i = phi i64 [ 0, %entry ], [ %init.next, %init ]
  %init.slot = getelementptr inbounds %RawArray.Big, %RawArray.Big addrspace(1)* %elements, i64 0, i32 1, i64 %i
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %b0, i8 addrspace(1)* %array, i8 addrspace(1)* addrspace(1)* %init.slot, i32 0)
  %init.next = add nuw i64 %i, 1
  %init.done = icmp eq i64 %init.next, 100000001
  br i1 %init.done, label %overwrite, label %init

overwrite:
  %j = phi i64 [ 0, %init ], [ %overwrite.next, %overwrite ]
  %bi = call i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Big.ti to i8*), i32 16)
  %bi.field = getelementptr inbounds i8, i8 addrspace(1)* %bi, i64 8
  %bi.i1 = bitcast i8 addrspace(1)* %bi.field to i64 addrspace(1)*
  store i64 %j, i64 addrspace(1)* %bi.i1, align 8
  %overwrite.slot = getelementptr inbounds %RawArray.Big, %RawArray.Big addrspace(1)* %elements, i64 0, i32 1, i64 %j
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %bi, i8 addrspace(1)* %array, i8 addrspace(1)* addrspace(1)* %overwrite.slot, i32 0)
  %overwrite.next = add nuw i64 %j, 1
  %overwrite.done = icmp eq i64 %overwrite.next, 100000000
  br i1 %overwrite.done, label %exit, label %overwrite

exit:
  %read.slot = getelementptr inbounds %RawArray.Big, %RawArray.Big addrspace(1)* %elements, i64 0, i32 1, i64 10
  %value = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %array, i8 addrspace(1)* addrspace(1)* %read.slot)
  %read.field = getelementptr inbounds i8, i8 addrspace(1)* %value, i64 8
  %read.i1 = bitcast i8 addrspace(1)* %read.field to i64 addrspace(1)*
  %result = load i64, i64 addrspace(1)* %read.i1, align 8
  ret i64 %result
}

; Positive control: a 4-element array fits the stack, so both allocations are
; still promoted.
; STACK-LABEL: define i64 @store_into_small_array(
; STACK-NEXT: entry:
; STACK-DAG: alloca { %TypeInfo*, { %ArrayBase, [4 x i8 addrspace(1)*] } }
; STACK-DAG: alloca { %TypeInfo*, %Big }
; STACK-NOT: @CJ_MCC_New
; STACK: ret i64
; STACK-NEXT: }
define i64 @store_into_small_array() gc "cangjie" {
entry:
  %array = call i8 addrspace(1)* @CJ_MCC_NewObjArray(i8* bitcast (%TypeInfo* @RawArray.Big.ti to i8*), i64 4, i64 poison)
  %big = call i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Big.ti to i8*), i32 16)
  %field = getelementptr inbounds i8, i8 addrspace(1)* %big, i64 8
  %i1 = bitcast i8 addrspace(1)* %field to i64 addrspace(1)*
  store i64 10, i64 addrspace(1)* %i1, align 8
  %payload = getelementptr inbounds i8, i8 addrspace(1)* %array, i64 8
  %elements = bitcast i8 addrspace(1)* %payload to %RawArray.Big addrspace(1)*
  %slot = getelementptr inbounds %RawArray.Big, %RawArray.Big addrspace(1)* %elements, i64 0, i32 1, i64 3
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %big, i8 addrspace(1)* %array, i8 addrspace(1)* addrspace(1)* %slot, i32 0)
  %value = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %array, i8 addrspace(1)* addrspace(1)* %slot)
  %read.field = getelementptr inbounds i8, i8 addrspace(1)* %value, i64 8
  %read.i1 = bitcast i8 addrspace(1)* %read.field to i64 addrspace(1)*
  %result = load i64, i64 addrspace(1)* %read.i1, align 8
  ret i64 %result
}

!0 = !{%Big undef}
!1 = !{%RawArray.Big undef}
