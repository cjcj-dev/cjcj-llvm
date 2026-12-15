; RUN: opt -opaque-pointers -passes=cj-pea -S %s | FileCheck %s

target datalayout = "e-p:64:64-p1:64:64-i64:64"
%Payload = type { i64 }
%Pair = type { i64, ptr addrspace(1) }
%TypeInfo = type { ptr, i8, i8, i16, i32, ptr, i32, i8, i8, i16, ptr, ptr, ptr, ptr, ptr, ptr, ptr, ptr }
@plain.ti = global %TypeInfo { ptr null, i8 -128, i8 0, i16 1, i32 8, ptr null, i32 0, i8 8, i8 0, i16 0, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null }, !RelatedType !0
@layout = external global %Payload
!0 = !{%Payload undef}

declare ptr addrspace(1) @CJ_MCC_NewObject(ptr, i32)
declare ptr addrspace(1) @llvm.ptrmask.p1.i64(ptr addrspace(1), i64)
declare void @llvm.cj.gcwrite.ref(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1))
declare void @llvm.memcpy.p0.p1.i64(ptr, ptr addrspace(1), i64, i1 immarg)

; CHECK-LABEL: @publish(
; CHECK: %obj = call ptr addrspace(1) @CJ_MCC_NewObject
; CHECK: @llvm.ptrmask.p1.i64(ptr addrspace(1) %obj
; CHECK: @llvm.cj.gcwrite.ref(ptr addrspace(1) %plain
define void @publish(ptr addrspace(1) %owner) gc "cangjie" {
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @plain.ti, i32 16)
  %plain = call ptr addrspace(1) @llvm.ptrmask.p1.i64(ptr addrspace(1) %obj, i64 281474976710655)
  %slot = getelementptr i8, ptr addrspace(1) %owner, i64 8
  call void @llvm.cj.gcwrite.ref(ptr addrspace(1) %plain, ptr addrspace(1) %owner, ptr addrspace(1) %slot)
  ret void
}

; CHECK-LABEL: @masked_owner(
; CHECK: %obj = call ptr addrspace(1) @CJ_MCC_NewObject
define void @masked_owner(ptr addrspace(1) %owner, i1 %write) gc "cangjie" {
  %plain = call ptr addrspace(1) @llvm.ptrmask.p1.i64(ptr addrspace(1) %owner, i64 281474976710655)
  br i1 %write, label %publish, label %done

publish:
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @plain.ti, i32 16)
  %slot = getelementptr i8, ptr addrspace(1) %plain, i64 8
  call void @llvm.cj.gcwrite.ref(ptr addrspace(1) %obj, ptr addrspace(1) %owner, ptr addrspace(1) %slot)
  br label %done

done:
  ret void
}

; The masked source retains its scalar-only layout. Copying its eight bytes
; into the first field leaves the reference in the second field local.
; CHECK-LABEL: @copy_scalar(
; CHECK: alloca { ptr, %Payload }
; CHECK-NOT: @CJ_MCC_NewObject
; CHECK: call void @llvm.memcpy.p0.p1.i64
; CHECK: ret i64
define i64 @copy_scalar(ptr addrspace(1) byval(%Payload) %source) gc "cangjie" {
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @plain.ti, i32 16)
  %pair = alloca %Pair, align 8
  %ref = getelementptr inbounds %Pair, ptr %pair, i32 0, i32 1
  store ptr addrspace(1) %obj, ptr %ref, align 8
  %plain = call ptr addrspace(1) @llvm.ptrmask.p1.i64(ptr addrspace(1) %source, i64 281474976710655)
  call void @llvm.memcpy.p0.p1.i64(ptr %pair, ptr addrspace(1) %plain, i64 8, i1 false)
  %value = load i64, ptr %pair, align 8
  ret i64 %value
}

; CHECK-LABEL: @local(
; CHECK: alloca { ptr, %Payload }
; CHECK-NOT: @CJ_MCC_NewObject
; CHECK: ret i64
define i64 @local(i64 %x) gc "cangjie" {
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @plain.ti, i32 16)
  %field = getelementptr i8, ptr addrspace(1) %obj, i64 8
  store i64 %x, ptr addrspace(1) %field
  %result = load i64, ptr addrspace(1) %field
  ret i64 %result
}
