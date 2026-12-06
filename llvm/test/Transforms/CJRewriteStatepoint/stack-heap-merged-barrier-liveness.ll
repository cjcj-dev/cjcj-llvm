; RUN: opt -cj-rewrite-statepoint -S < %s | FileCheck %s
; RUN: opt -passes=cj-rewrite-statepoint -S < %s | FileCheck %s

; A RawArray whose storage starts on the stack and may be replaced by a heap
; copy: CJGCInstrRestore gives the barrier a null base for the stack leaf, so
; the only link from the barrier back to %alloc is the data pointer, reached
; through a phi, an addrspacecast and a non-inbounds GEP. The barrier read
; after the safepoint must keep the stack slots in the stack map.

target datalayout = "e-p:64:64-p1:64:64"

%ArrayBase = type { i8*, i64 }
%Raw = type { %ArrayBase, [4 x i8 addrspace(1)*] }

declare void @safepoint()
declare i8 addrspace(1)* @CJ_MCC_NewObjectStub(i8*, i32)
declare void @llvm.memset.p0i8.i64(i8* nocapture writeonly, i8, i64, i1 immarg)
declare i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*)
declare void @llvm.cj.gcwrite.ref(i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...)
declare void @llvm.cj.gcread.generic(i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)*, i32)

; CHECK-LABEL: define i8 addrspace(1)* @merged_read(
; CHECK: join:
; CHECK: @llvm.cj.gc.statepoint{{.*}}@safepoint{{.*}}"struct-live"({{.*}}%Raw* %alloc{{[,)]}}
; CHECK: @llvm.cj.gcread.ref(
define i8 addrspace(1)* @merged_read(i1 %c, i8* %klass) gc "cangjie" {
entry:
  %alloc = alloca %Raw, align 8
  %bytes = bitcast %Raw* %alloc to i8*
  call void @llvm.memset.p0i8.i64(i8* %bytes, i8 0, i64 48, i1 false)
  %data.stack = addrspacecast i8* %bytes to i8 addrspace(1)*
  br i1 %c, label %grow, label %join

grow:
  %heap = call i8 addrspace(1)* @CJ_MCC_NewObjectStub(i8* %klass, i32 48)
  br label %join

join:
  %base.phi = phi i8 addrspace(1)* [ null, %entry ], [ %heap, %grow ]
  %data.phi = phi i8 addrspace(1)* [ %data.stack, %entry ], [ %heap, %grow ]
  %field.i8 = getelementptr i8, i8 addrspace(1)* %data.phi, i64 24
  %field = bitcast i8 addrspace(1)* %field.i8 to i8 addrspace(1)* addrspace(1)*
  call void @safepoint()
  %v = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base.phi, i8 addrspace(1)* addrspace(1)* %field)
  ret i8 addrspace(1)* %v
}

; A barrier write to one slot through the merged pointer cannot kill the
; other slots; the later barrier read still needs %alloc at both safepoints.
; CHECK-LABEL: define i8 addrspace(1)* @merged_write_then_read(
; CHECK: join:
; CHECK: @llvm.cj.gc.statepoint{{.*}}@safepoint{{.*}}"struct-live"({{.*}}%Raw* %alloc{{[,)]}}
; CHECK: @llvm.cj.gcwrite.ref(
; CHECK: @llvm.cj.gc.statepoint{{.*}}@safepoint{{.*}}"struct-live"({{.*}}%Raw* %alloc{{[,)]}}
; CHECK: @llvm.cj.gcread.ref(
define i8 addrspace(1)* @merged_write_then_read(i1 %c, i8* %klass, i8 addrspace(1)* %val) gc "cangjie" {
entry:
  %alloc = alloca %Raw, align 8
  %bytes = bitcast %Raw* %alloc to i8*
  call void @llvm.memset.p0i8.i64(i8* %bytes, i8 0, i64 48, i1 false)
  %data.stack = addrspacecast i8* %bytes to i8 addrspace(1)*
  br i1 %c, label %grow, label %join

grow:
  %heap = call i8 addrspace(1)* @CJ_MCC_NewObjectStub(i8* %klass, i32 48)
  br label %join

join:
  %base.phi = phi i8 addrspace(1)* [ null, %entry ], [ %heap, %grow ]
  %data.phi = phi i8 addrspace(1)* [ %data.stack, %entry ], [ %heap, %grow ]
  %w.i8 = getelementptr i8, i8 addrspace(1)* %data.phi, i64 16
  %w = bitcast i8 addrspace(1)* %w.i8 to i8 addrspace(1)* addrspace(1)*
  %r.i8 = getelementptr i8, i8 addrspace(1)* %data.phi, i64 32
  %r = bitcast i8 addrspace(1)* %r.i8 to i8 addrspace(1)* addrspace(1)*
  call void @safepoint()
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %val, i8 addrspace(1)* %base.phi, i8 addrspace(1)* addrspace(1)* %w)
  call void @safepoint()
  %v = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base.phi, i8 addrspace(1)* addrspace(1)* %r)
  ret i8 addrspace(1)* %v
}

; An intrinsic without a dedicated model falls back to the generic call
; handling, so its stack source operand is a use at the earlier safepoint.
; CHECK-LABEL: define void @generic_read_source(
; CHECK: @llvm.cj.gc.statepoint{{.*}}@safepoint{{.*}}"struct-live"({{.*}}%Raw* %alloc{{[,)]}}
; CHECK: @llvm.cj.gcread.generic(
define void @generic_read_source(i8 addrspace(1)* %dst, i8 addrspace(1)* %obj) gc "cangjie" {
entry:
  %alloc = alloca %Raw, align 8
  %bytes = bitcast %Raw* %alloc to i8*
  call void @llvm.memset.p0i8.i64(i8* %bytes, i8 0, i64 48, i1 false)
  %src = addrspacecast i8* %bytes to i8 addrspace(1)*
  call void @safepoint()
  call void @llvm.cj.gcread.generic(i8 addrspace(1)* %dst, i8 addrspace(1)* null, i8 addrspace(1)* %src, i32 48)
  ret void
}
