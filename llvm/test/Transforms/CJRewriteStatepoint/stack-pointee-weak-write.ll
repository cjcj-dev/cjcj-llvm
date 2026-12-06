; RUN: opt -passes=cj-rewrite-statepoint -S < %s | FileCheck %s

target datalayout = "e-p:64:64-p1:64:64"

%Holder = type { [2 x i8 addrspace(1)*] }
%Cell = type { i8 addrspace(1)* }

declare void @safepoint()
declare void @observe(%Holder*) "gc-leaf-function"
declare void @llvm.memcpy.p0i8.p0i8.i64(i8*, i8*, i64, i1 immarg)
declare void @llvm.memset.p0i8.i64(i8*, i8, i64, i1 immarg)

; A safepoint reports the holder and the fields of the stack objects it may
; reference. An indexed copy adds a possible pointee, and an indexed clear or
; store may leave both pointees reachable. A full clear removes both.
; CHECK-LABEL: define void @indexed_stack_pointees(
; CHECK-COUNT-3: @llvm.cj.gc.statepoint{{.*}}@safepoint{{.*}}[ "struct-live"(%Holder* %dst, %Cell* %old, %Cell* %new) ]
; CHECK: @llvm.cj.gc.statepoint{{.*}}@safepoint{{.*}}[ "struct-live"(%Holder* %dst) ]
define void @indexed_stack_pointees(i64 %copy.index, i64 %clear.index, i64 %store.index) gc "cangjie" {
entry:
  %dst = alloca %Holder, align 8
  %src = alloca %Cell, align 8
  %old = alloca %Cell, align 8
  %new = alloca %Cell, align 8
  %dst.bytes = bitcast %Holder* %dst to i8*
  %src.bytes = bitcast %Cell* %src to i8*
  %old.addr = addrspacecast %Cell* %old to i8 addrspace(1)*
  %new.addr = addrspacecast %Cell* %new to i8 addrspace(1)*
  %dst.first = getelementptr inbounds %Holder, %Holder* %dst, i64 0, i32 0, i64 0
  %src.field = getelementptr inbounds %Cell, %Cell* %src, i64 0, i32 0
  call void @llvm.memset.p0i8.i64(i8* %dst.bytes, i8 0, i64 16, i1 false)
  store i8 addrspace(1)* %old.addr, i8 addrspace(1)** %dst.first, align 8
  store i8 addrspace(1)* %new.addr, i8 addrspace(1)** %src.field, align 8

  %copy.field = getelementptr inbounds %Holder, %Holder* %dst, i64 0, i32 0, i64 %copy.index
  %copy.ptr = bitcast i8 addrspace(1)** %copy.field to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* %copy.ptr, i8* %src.bytes, i64 8, i1 false)
  call void @safepoint()
  call void @observe(%Holder* %dst)

  %clear.field = getelementptr inbounds %Holder, %Holder* %dst, i64 0, i32 0, i64 %clear.index
  %clear.ptr = bitcast i8 addrspace(1)** %clear.field to i8*
  call void @llvm.memset.p0i8.i64(i8* %clear.ptr, i8 0, i64 8, i1 false)
  call void @safepoint()
  call void @observe(%Holder* %dst)

  %store.field = getelementptr inbounds %Holder, %Holder* %dst, i64 0, i32 0, i64 %store.index
  store i8 addrspace(1)* null, i8 addrspace(1)** %store.field, align 8
  call void @safepoint()
  call void @observe(%Holder* %dst)

  call void @llvm.memset.p0i8.i64(i8* %dst.bytes, i8 0, i64 16, i1 false)
  call void @safepoint()
  call void @observe(%Holder* %dst)
  ret void
}

declare i8 addrspace(1)* @CJ_MCC_NewObjectStub(i8*, i32)
declare void @llvm.memcpy.p0i8.p1i8.i64(i8*, i8 addrspace(1)*, i64, i1 immarg)
declare void @llvm.memcpy.p1i8.p0i8.i64(i8 addrspace(1)*, i8*, i64, i1 immarg)

; A copy of unknown size through a phi that merges a stack object with a heap
; object has no known range, so it is treated as a possible copy between the
; whole objects.  findAllocaInsts reports such a phi as a GC pointer, but the
; stack side must still be collected: the source's pointee %new reaches %dst
; and stays live while %dst is.
; CHECK-LABEL: define void @merged_source_unknown_copy(
; CHECK: join:
; CHECK: @llvm.cj.gc.statepoint{{.*}}@safepoint{{.*}}[ "struct-live"(%Holder* %dst, %Cell* %new) ]
define void @merged_source_unknown_copy(i1 %c, i8* %klass, i64 %n) gc "cangjie" {
entry:
  %dst = alloca %Holder, align 8
  %src = alloca %Cell, align 8
  %new = alloca %Cell, align 8
  %dst.bytes = bitcast %Holder* %dst to i8*
  %src.field = getelementptr inbounds %Cell, %Cell* %src, i64 0, i32 0
  %new.addr = addrspacecast %Cell* %new to i8 addrspace(1)*
  call void @llvm.memset.p0i8.i64(i8* %dst.bytes, i8 0, i64 16, i1 false)
  store i8 addrspace(1)* %new.addr, i8 addrspace(1)** %src.field, align 8
  %src.stack = addrspacecast %Cell* %src to i8 addrspace(1)*
  br i1 %c, label %heap, label %join

heap:
  %obj = call i8 addrspace(1)* @CJ_MCC_NewObjectStub(i8* %klass, i32 8)
  br label %join

join:
  %src.phi = phi i8 addrspace(1)* [ %src.stack, %entry ], [ %obj, %heap ]
  call void @llvm.memcpy.p0i8.p1i8.i64(i8* %dst.bytes, i8 addrspace(1)* %src.phi, i64 %n, i1 false)
  call void @safepoint()
  call void @observe(%Holder* %dst)
  ret void
}

; The same holds when the merged phi is the destination of the copy.
; CHECK-LABEL: define void @merged_dest_unknown_copy(
; CHECK: join:
; CHECK: @llvm.cj.gc.statepoint{{.*}}@safepoint{{.*}}[ "struct-live"(%Holder* %dst, %Cell* %new) ]
define void @merged_dest_unknown_copy(i1 %c, i8* %klass, i64 %n) gc "cangjie" {
entry:
  %dst = alloca %Holder, align 8
  %src = alloca %Cell, align 8
  %new = alloca %Cell, align 8
  %dst.bytes = bitcast %Holder* %dst to i8*
  %src.bytes = bitcast %Cell* %src to i8*
  %src.field = getelementptr inbounds %Cell, %Cell* %src, i64 0, i32 0
  %new.addr = addrspacecast %Cell* %new to i8 addrspace(1)*
  call void @llvm.memset.p0i8.i64(i8* %dst.bytes, i8 0, i64 16, i1 false)
  store i8 addrspace(1)* %new.addr, i8 addrspace(1)** %src.field, align 8
  %dst.stack = addrspacecast %Holder* %dst to i8 addrspace(1)*
  br i1 %c, label %heap, label %join

heap:
  %obj = call i8 addrspace(1)* @CJ_MCC_NewObjectStub(i8* %klass, i32 16)
  br label %join

join:
  %dst.phi = phi i8 addrspace(1)* [ %dst.stack, %entry ], [ %obj, %heap ]
  call void @llvm.memcpy.p1i8.p0i8.i64(i8 addrspace(1)* %dst.phi, i8* %src.bytes, i64 %n, i1 false)
  call void @safepoint()
  call void @observe(%Holder* %dst)
  ret void
}
