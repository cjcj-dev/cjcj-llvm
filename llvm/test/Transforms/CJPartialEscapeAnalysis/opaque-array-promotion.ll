; RUN: opt -opaque-pointers -passes='cgscc(cj-pea),verify' -S -mtriple=x86_64-unknown-linux-gnu -data-layout=e-p:64:64-i64:64 %s | FileCheck %s --check-prefixes=CHECK,X64
; RUN: opt -opaque-pointers -passes='cgscc(cj-pea),verify' -S -mtriple=wasm32-unknown-wasi -data-layout=e-p:32:32-i64:64 %s | FileCheck %s --check-prefixes=CHECK,WASM

%TypeInfo = type { i8 }
%ArrayBase = type { i64 }
%ArrayLayout = type { %ArrayBase, [0 x i64] }
@array.ti = external global %TypeInfo, !RelatedType !0

declare ptr addrspace(1) @CJ_MCC_NewArray(ptr, i64)

define i64 @array_on_stack() gc "cangjie" {
; CHECK-LABEL: define i64 @array_on_stack()
; X64: [[ARRAY:%.*]] = alloca { ptr, { %ArrayBase, [2 x i64] } }, align 8
; WASM: [[ARRAY:%.*]] = alloca { ptr, i32, { %ArrayBase, [2 x i64] } }, align 8
; CHECK-NOT: call ptr addrspace(1) @CJ_MCC_NewArray
; X64: [[LAYOUT:%.*]] = getelementptr inbounds { ptr, { %ArrayBase, [2 x i64] } }, ptr [[ARRAY]], i32 0, i32 1
; WASM: [[LAYOUT:%.*]] = getelementptr inbounds { ptr, i32, { %ArrayBase, [2 x i64] } }, ptr [[ARRAY]], i32 0, i32 2
; CHECK-NEXT: [[LENGTH:%.*]] = getelementptr inbounds { %ArrayBase, [2 x i64] }, ptr [[LAYOUT]], i32 0, i32 0, i32 0
; CHECK-NEXT: store i64 2, ptr [[LENGTH]], align 8
; CHECK-NEXT: store ptr @array.ti, ptr [[ARRAY]]
; WASM-NEXT: [[WORD:%.*]] = getelementptr inbounds {{.*}}, ptr [[ARRAY]], i32 0, i32 1
; WASM-NEXT: store i32 0, ptr [[WORD]]
; CHECK-NEXT: [[DATA:%.*]] = getelementptr inbounds i8, ptr [[ARRAY]], i32 16
; CHECK-NEXT: call void @llvm.memset.p0.i64(ptr [[DATA]], i8 0, i64 16, i1 false)
; CHECK: ret i64
  %array = call ptr addrspace(1) @CJ_MCC_NewArray(ptr @array.ti, i64 2)
  %data = getelementptr inbounds i8, ptr addrspace(1) %array, i32 16
  %element = load i64, ptr addrspace(1) %data, align 8
  ret i64 %element
}

!0 = !{%ArrayLayout undef}
