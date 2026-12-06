; RUN: opt -passes='cj-rewrite-statepoint<O0>' -S %s | FileCheck %s
; RUN: opt -passes='cj-rewrite-statepoint<O2>' -S %s | FileCheck %s
;
; Both boxes are live at testattr, before either arm clears its payload.
target triple = "x86_64-unknown-linux-gnu"

%TypeInfo = type { i64 }
%Opt = type { i8 addrspace(1)* }
%Box = type { %TypeInfo*, %Opt }
@ti = global %TypeInfo zeroinitializer

; CHECK-LABEL: define {{.*}}@header(
; CHECK: %a1 = alloca %Box
; CHECK-NEXT: %[[A:.*]] = bitcast %Box* %a1 to i8*
; CHECK-NEXT: call void @llvm.memset{{.*}}%[[A]], i8 0, i64 16
; CHECK: %a2 = alloca %Box
; CHECK-NEXT: %[[B:.*]] = bitcast %Box* %a2 to i8*
; CHECK-NEXT: call void @llvm.memset{{.*}}%[[B]], i8 0, i64 16
; CHECK: store i8* bitcast (%TypeInfo* @ti to i8*), i8** %h1
; CHECK: store i8* bitcast (%TypeInfo* @ti to i8*), i8** %h2
; CHECK: @llvm.cj.gc.statepoint{{.*}}@testattr{{.*}}"struct-live"({{%Box\* %a2, %Box\* %a1|%Box\* %a1, %Box\* %a2}})
define i8 addrspace(1)* @header(i1 %c1, void (i8 addrspace(1)*)* %fa, void (i8 addrspace(1)*)* %fb) gc "cangjie" {
entry:
  %a1 = alloca %Box
  %a2 = alloca %Box
  %h1 = bitcast %Box* %a1 to i8**
  store i8* bitcast (%TypeInfo* @ti to i8*), i8** %h1
  %h2 = bitcast %Box* %a2 to i8**
  store i8* bitcast (%TypeInfo* @ti to i8*), i8** %h2
  call void @testattr()
  br i1 %c1, label %core, label %other
core:
  %b1 = bitcast %Box* %a1 to i8*
  %p1 = getelementptr i8, i8* %b1, i32 8
  call void @llvm.memset.p0i8.i64(i8* align 8 %p1, i8 0, i64 8, i1 false)
  %o1 = addrspacecast %Box* %a1 to i8 addrspace(1)*
  br label %join
other:
  %b2 = bitcast %Box* %a2 to i8*
  %p2 = getelementptr i8, i8* %b2, i32 8
  call void @llvm.memset.p0i8.i64(i8* align 8 %p2, i8 0, i64 8, i1 false)
  %o2 = addrspacecast %Box* %a2 to i8 addrspace(1)*
  br label %join
join:
  %fn = phi void (i8 addrspace(1)*)* [ %fa, %core ], [ %fb, %other ]
  %o = phi i8 addrspace(1)* [ %o1, %core ], [ %o2, %other ]
  %p = phi i8* [ %p1, %core ], [ %p2, %other ]
  call void %fn(i8 addrspace(1)* %o)
  %pc = bitcast i8* %p to i8 addrspace(1)**
  %v = load i8 addrspace(1)*, i8 addrspace(1)** %pc
  ret i8 addrspace(1)* %v
}

declare void @llvm.memset.p0i8.i64(i8* nocapture writeonly, i8, i64, i1 immarg)
declare void @testattr()

%Pair = type { %TypeInfo*, i8 addrspace(1)*, i8 addrspace(1)* }

; Each root has been cleared by an entry null store.
; CHECK-LABEL: define void @covered(
; CHECK-NOT: @llvm.memset{{.*}}i64 24
; CHECK: @llvm.cj.gc.statepoint{{.*}}@testattr
define void @covered(i1 %cond, %Pair* %other) gc "cangjie" {
entry:
  %box = alloca %Pair
  %first = getelementptr %Pair, %Pair* %box, i32 0, i32 1
  store i8 addrspace(1)* null, i8 addrspace(1)** %first
  %second = getelementptr %Pair, %Pair* %box, i32 0, i32 2
  store i8 addrspace(1)* null, i8 addrspace(1)** %second
  call void @testattr()
  %merged = select i1 %cond, %Pair* %box, %Pair* %other
  call void @use_pair(%Pair* %merged)
  ret void
}

; CHECK-LABEL: define void @partial(
; CHECK: %box = alloca %Box
; CHECK-NEXT: %[[BOX:.*]] = bitcast %Box* %box to i8*
; CHECK-NEXT: call void @llvm.memset{{.*}}%[[BOX]], i8 0, i64 16
; CHECK: call void @llvm.memset{{.*}}%header, i8 0, i64 8
; CHECK: @llvm.cj.gc.statepoint{{.*}}@testattr
define void @partial(i1 %cond, %Box* %other) gc "cangjie" {
entry:
  %box = alloca %Box
  %header = bitcast %Box* %box to i8*
  call void @llvm.memset.p0i8.i64(i8* %header, i8 0, i64 8, i1 false)
  call void @testattr()
  %merged = select i1 %cond, %Box* %box, %Box* %other
  call void @use_box(%Box* %merged)
  ret void
}

declare void @use_pair(%Pair*)
declare void @use_box(%Box*)
