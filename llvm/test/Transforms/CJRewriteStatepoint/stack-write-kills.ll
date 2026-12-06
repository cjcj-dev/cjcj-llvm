; RUN: opt -passes=cj-rewrite-statepoint -large-struct-size-threshold=5 -S < %s | FileCheck %s
; RUN: opt -cj-rewrite-statepoint -large-struct-size-threshold=5 -S < %s | FileCheck %s

target datalayout = "e-p:64:64-p1:64:64"

%ArrayBase = type { i64, i64 }
%Pack = type { [64 x i8], i8 addrspace(1)*, i64 }
%Packs = type { %ArrayBase, [5 x %Pack] }
%Large = type { [6 x i8 addrspace(1)*] }
%Pair = type { i8 addrspace(1)*, i64, i8 addrspace(1)* }

declare void @safepoint()
declare void @observe_packs(%Packs*) #0
declare void @observe_pair(%Pair*) #0
declare void @llvm.memcpy.p0i8.p0i8.i64(i8*, i8*, i64, i1 immarg)
declare void @llvm.memset.p0i8.i64(i8*, i8, i64, i1 immarg)
declare void @llvm.lifetime.start.p0i8(i64 immarg, i8* nocapture)

; The whole %Packs operand represents its five GC slots. Each iteration
; overwrites just one pack, and the next safepoint can see any of the others.
; CHECK-LABEL: define void @indexed_memcpy(
; CHECK: loop:
; CHECK: @llvm.cj.gc.statepoint{{.*}}@safepoint{{.*}}[ "struct-live"({{.*}}%Packs* %arr{{[,)]}}
define void @indexed_memcpy(i64 %idx) gc "cangjie" {
entry:
  %arr = alloca %Packs, align 8
  %copy = alloca %Pack, align 8
  %arr.bytes = bitcast %Packs* %arr to i8*
  %copy.bytes = bitcast %Pack* %copy to i8*
  call void @llvm.memset.p0i8.i64(i8* %arr.bytes, i8 0, i64 416, i1 false)
  call void @llvm.memset.p0i8.i64(i8* %copy.bytes, i8 0, i64 80, i1 false)
  br label %loop

loop:
  %i = phi i64 [ %idx, %entry ], [ %next, %loop ]
  %elem = getelementptr inbounds %Packs, %Packs* %arr, i64 0, i32 1, i64 %i
  %dst = bitcast %Pack* %elem to i8*
  call void @safepoint()
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* %dst, i8* %copy.bytes, i64 80, i1 false)
  call void @observe_packs(%Packs* %arr)
  %next = add i64 %i, 1
  %again = icmp ult i64 %next, 5
  br i1 %again, label %loop, label %exit

exit:
  ret void
}

; CHECK-LABEL: define void @indexed_split_copy(
; CHECK: loop:
; CHECK: @llvm.cj.gc.statepoint{{.*}}@safepoint{{.*}}[ "struct-live"({{.*}}%Packs* %arr{{[,)]}}
define void @indexed_split_copy(i64 %idx) gc "cangjie" {
entry:
  %arr = alloca %Packs, align 8
  %copy = alloca %Pack, align 8
  %arr.bytes = bitcast %Packs* %arr to i8*
  %copy.bytes = bitcast %Pack* %copy to i8*
  %src.ref = getelementptr inbounds %Pack, %Pack* %copy, i64 0, i32 1
  call void @llvm.memset.p0i8.i64(i8* %arr.bytes, i8 0, i64 416, i1 false)
  call void @llvm.memset.p0i8.i64(i8* %copy.bytes, i8 0, i64 80, i1 false)
  br label %loop

loop:
  %i = phi i64 [ %idx, %entry ], [ %next, %loop ]
  %elem = getelementptr inbounds %Packs, %Packs* %arr, i64 0, i32 1, i64 %i
  %dst = bitcast %Pack* %elem to i8*
  %dst.ref = getelementptr inbounds %Pack, %Pack* %elem, i64 0, i32 1
  call void @safepoint()
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* %dst, i8* %copy.bytes, i64 64, i1 false)
  %ref = load i8 addrspace(1)*, i8 addrspace(1)** %src.ref, align 8
  store i8 addrspace(1)* %ref, i8 addrspace(1)** %dst.ref, align 8
  call void @observe_packs(%Packs* %arr)
  %next = add i64 %i, 1
  %again = icmp ult i64 %next, 5
  br i1 %again, label %loop, label %exit

exit:
  ret void
}

; CHECK-LABEL: define void @indexed_memset(
; CHECK: @llvm.cj.gc.statepoint{{.*}}@safepoint{{.*}}[ "struct-live"(%Packs* %arr) ]
define void @indexed_memset(i64 %i) gc "cangjie" {
entry:
  %arr = alloca %Packs, align 8
  %bytes = bitcast %Packs* %arr to i8*
  call void @llvm.memset.p0i8.i64(i8* %bytes, i8 0, i64 416, i1 false)
  %elem = getelementptr inbounds %Packs, %Packs* %arr, i64 0, i32 1, i64 %i
  %dst = bitcast %Pack* %elem to i8*
  call void @safepoint()
  call void @llvm.memset.p0i8.i64(i8* %dst, i8 0, i64 80, i1 false)
  call void @observe_packs(%Packs* %arr)
  ret void
}

; CHECK-LABEL: define void @dynamic_memcpy(
; CHECK: @llvm.cj.gc.statepoint{{.*}}@safepoint{{.*}}[ "struct-live"(%Pair* %dst) ]
define void @dynamic_memcpy(i8* %src, i64 %len) gc "cangjie" {
entry:
  %dst = alloca %Pair, align 8
  %bytes = bitcast %Pair* %dst to i8*
  call void @llvm.memset.p0i8.i64(i8* %bytes, i8 0, i64 24, i1 false)
  call void @safepoint()
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* %bytes, i8* %src, i64 %len, i1 false)
  call void @observe_pair(%Pair* %dst)
  ret void
}

; A partial copy and a single-field store each leave the large root live.
; CHECK-LABEL: define i8 addrspace(1)* @large_partial_writes(
; CHECK: @llvm.cj.gc.statepoint{{.*}}@safepoint{{.*}}[ "struct-live"(%Large* %dst) ]
; CHECK: @llvm.cj.gc.statepoint{{.*}}@safepoint{{.*}}[ "struct-live"(%Large* %dst) ]
define i8 addrspace(1)* @large_partial_writes(i8* %src) gc "cangjie" {
entry:
  %dst = alloca %Large, align 8
  %bytes = bitcast %Large* %dst to i8*
  %second = getelementptr inbounds %Large, %Large* %dst, i64 0, i32 0, i64 1
  %last = getelementptr inbounds %Large, %Large* %dst, i64 0, i32 0, i64 5
  call void @llvm.memset.p0i8.i64(i8* %bytes, i8 0, i64 48, i1 false)
  call void @safepoint()
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* %bytes, i8* %src, i64 8, i1 false)
  call void @safepoint()
  store i8 addrspace(1)* null, i8 addrspace(1)** %second, align 8
  %ref = load i8 addrspace(1)*, i8 addrspace(1)** %last, align 8
  ret i8 addrspace(1)* %ref
}

; CHECK-LABEL: define void @partial_pointer_writes(
; CHECK: @llvm.cj.gc.statepoint{{.*}}@safepoint{{.*}}[ "struct-live"(%Pair* %dst) ]
define void @partial_pointer_writes() gc "cangjie" {
entry:
  %dst = alloca %Pair, align 8
  %bytes = bitcast %Pair* %dst to i8*
  %last = getelementptr inbounds %Pair, %Pair* %dst, i64 0, i32 2
  %last.low = bitcast i8 addrspace(1)** %last to i32*
  call void @llvm.memset.p0i8.i64(i8* %bytes, i8 0, i64 24, i1 false)
  call void @safepoint()
  call void @llvm.memset.p0i8.i64(i8* %bytes, i8 0, i64 4, i1 false)
  store i32 0, i32* %last.low, align 4
  call void @observe_pair(%Pair* %dst)
  ret void
}

; Covering the complete second slot kills it. Only the first slot is live.
; CHECK-LABEL: define void @exact_overwrite(
; CHECK: %[[FIRST:field[^ ]*]] = getelementptr inbounds i8, i8* {{%[^,]+}}, i64 0
; CHECK-NEXT: {{.*}}@llvm.cj.gc.statepoint{{.*}}@safepoint{{.*}}[ "struct-live"(i8* %[[FIRST]]) ]
define void @exact_overwrite(i8* %src) gc "cangjie" {
entry:
  %dst = alloca %Pair, align 8
  %bytes = bitcast %Pair* %dst to i8*
  %last = getelementptr inbounds i8, i8* %bytes, i64 16
  call void @llvm.memset.p0i8.i64(i8* %bytes, i8 0, i64 24, i1 false)
  call void @safepoint()
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* %last, i8* %src, i64 8, i1 false)
  call void @observe_pair(%Pair* %dst)
  ret void
}

; A finite lifetime marker only covers the first slot of this alloca.
; CHECK-LABEL: define i8 addrspace(1)* @bounded_lifetime(
; CHECK: %[[LAST:field[^ ]*]] = getelementptr inbounds i8, i8* {{%[^,]+}}, i64 16
; CHECK-NEXT: {{.*}}@llvm.cj.gc.statepoint{{.*}}@safepoint{{.*}}[ "struct-live"(i8* %[[LAST]]) ]
define i8 addrspace(1)* @bounded_lifetime() gc "cangjie" {
entry:
  %dst = alloca %Pair, align 8
  %bytes = bitcast %Pair* %dst to i8*
  %last = getelementptr inbounds %Pair, %Pair* %dst, i64 0, i32 2
  call void @llvm.memset.p0i8.i64(i8* %bytes, i8 0, i64 24, i1 false)
  call void @safepoint()
  call void @llvm.lifetime.start.p0i8(i64 8, i8* %bytes)
  %ref = load i8 addrspace(1)*, i8 addrspace(1)** %last, align 8
  ret i8 addrspace(1)* %ref
}

; CHECK-LABEL: define i8 addrspace(1)* @partial_pointer_alloca(
; CHECK: @llvm.cj.gc.statepoint{{.*}}@safepoint{{.*}}[ "struct-live"(i8 addrspace(1)** %slot) ]
define i8 addrspace(1)* @partial_pointer_alloca() gc "cangjie" {
entry:
  %slot = alloca i8 addrspace(1)*, align 8
  %bytes = bitcast i8 addrspace(1)** %slot to i8*
  %upper = getelementptr inbounds i8, i8* %bytes, i64 4
  store i8 addrspace(1)* null, i8 addrspace(1)** %slot, align 8
  call void @safepoint()
  call void @llvm.memset.p0i8.i64(i8* %upper, i8 0, i64 4, i1 false)
  %ref = load i8 addrspace(1)*, i8 addrspace(1)** %slot, align 8
  ret i8 addrspace(1)* %ref
}

attributes #0 = { "gc-leaf-function" }
