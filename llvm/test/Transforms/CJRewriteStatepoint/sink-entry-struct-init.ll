; RUN: opt -passes='default<O2>' --cangjie-pipeline -S < %s | FileCheck %s

; The frontend zeroes every struct alloca in the entry block.  At O2 the
; struct-live analysis sinks that initializer to the nearest common dominator
; of the other uses when the slot is only used on a path that runs at most
; once, so the entry safepoint poll no longer reports the slot and the hot
; path does not store to it.  Every case below keeps the initializer when the
; slot can be observed, or could be scanned by the GC, before that point.

target datalayout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-f80:128-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

%String = type { i8 addrspace(1)*, i32, i32 }

declare void @llvm.cj.memset.p0i8(i8*, i8, i64, i1)
declare void @make(%String* sret(%String))
declare void @consume(%String*)
declare void @work()
declare void @throw_it(%String*) noreturn

; Positive: the slot is only used on the cold path.  The entry poll must not
; report it, and the zero stores must sit in %cold before the sret call.
; CHECK-LABEL: define void @cold_only(
; CHECK: allocas:
; CHECK-NOT: store
; CHECK: @llvm.cj.gc.statepoint{{.*}}@CJ_MCC_HandleSafepoint
; CHECK-NOT: "struct-live"(%String* %s)
; CHECK: cold:
; CHECK-NEXT: store i8 addrspace(1)* null
; CHECK: @llvm.cj.gc.statepoint{{.*}}@make
define void @cold_only(i1 %c) gc "cangjie" {
allocas:
  %s = alloca %String, align 8
  %s.i8 = bitcast %String* %s to i8*
  call void @llvm.cj.memset.p0i8(i8* align 8 %s.i8, i8 0, i64 16, i1 false)
  store %String zeroinitializer, %String* %s, align 8
  br i1 %c, label %cold, label %hot

hot:
  call void @work()
  ret void

cold:
  call void @make(%String* sret(%String) %s)
  call void @throw_it(%String* %s)
  unreachable
}

%Pair = type { i8 addrspace(1)*, i8 addrspace(1)* }
%Box = type { i8 addrspace(1)* }

declare void @consume_pair(%Pair*)
declare void @consume_box(%Box*)

; Positive: a <2 x i64> zero store fully covers both 8-byte GC slots, so it
; defines both fields and the entry initializer sinks to the cold path.
; CHECK-LABEL: define void @vector_pair(
; CHECK: allocas:
; CHECK-NOT: store
; CHECK: @llvm.cj.gc.statepoint{{.*}}@CJ_MCC_HandleSafepoint
; CHECK-NOT: "struct-live"
; CHECK: hot:
; CHECK-NOT: "struct-live"
; CHECK: @llvm.cj.gc.statepoint{{.*}}@work
; CHECK-NOT: "struct-live"
; CHECK: cold:
; CHECK-NEXT: store <2 x i64> zeroinitializer
; CHECK-NEXT: @llvm.cj.gc.statepoint{{.*}}@consume_pair{{.*}}"struct-live"(%Pair* %s)
define void @vector_pair(i1 %c) gc "cangjie" {
allocas:
  %s = alloca %Pair, align 8
  %raw = bitcast %Pair* %s to i8*
  call void @llvm.cj.memset.p0i8(i8* align 8 %raw, i8 0, i64 16, i1 false)
  %v = bitcast %Pair* %s to <2 x i64>*
  store <2 x i64> zeroinitializer, <2 x i64>* %v, align 8
  br i1 %c, label %cold, label %hot

hot:
  call void @work()
  ret void

cold:
  call void @consume_pair(%Pair* %s)
  ret void
}

; Positive: a null pointer store and a full-width double zero store together
; cover both GC slots, so both stores sink together into the cold path.
; CHECK-LABEL: define void @mixed_pair(
; CHECK: allocas:
; CHECK-NOT: store
; CHECK: @llvm.cj.gc.statepoint{{.*}}@CJ_MCC_HandleSafepoint
; CHECK-NOT: "struct-live"
; CHECK: hot:
; CHECK-NOT: "struct-live"
; CHECK: @llvm.cj.gc.statepoint{{.*}}@work
; CHECK-NOT: "struct-live"
; CHECK: cold:
; CHECK-NEXT: store i8 addrspace(1)* null
; CHECK-NEXT: store double 0.000000e+00
; CHECK-NEXT: @llvm.cj.gc.statepoint{{.*}}@consume_pair{{.*}}"struct-live"(%Pair* %s)
define void @mixed_pair(i1 %c) gc "cangjie" {
allocas:
  %s = alloca %Pair, align 8
  %raw = bitcast %Pair* %s to i8*
  call void @llvm.cj.memset.p0i8(i8* align 8 %raw, i8 0, i64 16, i1 false)
  %first = getelementptr inbounds %Pair, %Pair* %s, i64 0, i32 0
  store i8 addrspace(1)* null, i8 addrspace(1)** %first, align 8
  %second = getelementptr inbounds %Pair, %Pair* %s, i64 0, i32 1
  %d = bitcast i8 addrspace(1)** %second to double*
  store double 0.0, double* %d, align 8
  br i1 %c, label %cold, label %hot

hot:
  call void @work()
  ret void

cold:
  call void @consume_pair(%Pair* %s)
  ret void
}

; Positive: SLP combines the two i32 zeros into one <2 x i32> zero store that
; covers the whole GC slot, so it still sinks into the cold path.
; CHECK-LABEL: define void @slp_box(
; CHECK: allocas:
; CHECK-NOT: store
; CHECK: @llvm.cj.gc.statepoint{{.*}}@CJ_MCC_HandleSafepoint
; CHECK-NOT: "struct-live"
; CHECK: hot:
; CHECK-NOT: "struct-live"
; CHECK: @llvm.cj.gc.statepoint{{.*}}@work
; CHECK-NOT: "struct-live"
; CHECK: cold:
; CHECK-NEXT: store <2 x i32> zeroinitializer
; CHECK-NEXT: @llvm.cj.gc.statepoint{{.*}}@consume_box{{.*}}"struct-live"(%Box* %s)
define void @slp_box(i1 %c) gc "cangjie" {
allocas:
  %s = alloca %Box, align 8
  %raw = bitcast %Box* %s to i8*
  call void @llvm.cj.memset.p0i8(i8* align 8 %raw, i8 0, i64 8, i1 false)
  %low = bitcast %Box* %s to i32*
  %high = getelementptr inbounds i32, i32* %low, i64 1
  store i32 0, i32* %low, align 8
  store i32 0, i32* %high, align 4
  br i1 %c, label %cold, label %hot

hot:
  call void @work()
  ret void

cold:
  call void @consume_box(%Box* %s)
  ret void
}
