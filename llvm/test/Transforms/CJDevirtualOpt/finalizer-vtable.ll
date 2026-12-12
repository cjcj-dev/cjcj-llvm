; RUN: opt --cangjie-pipeline -passes='cj-runtime-lowering,cj-devirtual-opt' -verify-each -S %s | FileCheck %s

%TypeInfo = type { ptr, i8, i8, i16, i32, ptr, i32, i8, i8, i16, ptr, ptr, ptr, ptr, ptr, ptr, ptr, ptr }
%ExtensionDef = type { i32, i8, i8, i16, ptr, ptr, ptr, ptr }
@A.ti = internal global %TypeInfo { ptr null, i8 -128, i8 0, i16 0, i32 0, ptr null, i32 0, i8 1, i8 0, i16 1, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null } #0
@B.ti = internal global %TypeInfo { ptr null, i8 -128, i8 0, i16 0, i32 0, ptr null, i32 0, i8 1, i8 0, i16 1, ptr null, ptr null, ptr null, ptr null, ptr @A.ti, ptr @table, ptr null, ptr null } #0
@table = internal global [1 x ptr] [ptr @B_ed_A]
@B_ed_A = internal global %ExtensionDef { i32 0, i8 1, i8 -128, i16 2, ptr @B.ti, ptr @A.ti, ptr null, ptr @methods }
@methods = internal global [2 x ptr] [ptr @method, ptr inttoptr (i64 1 to ptr)]

declare ptr addrspace(1) @CJ_MCC_NewObject(ptr, i32)
declare ptr addrspace(1) @CJ_MCC_OnFinalizerCreated(ptr addrspace(1))
declare ptr @llvm.cj.get.vtable.func(ptr, i64, i64, ptr)
declare void @CJ_MCC_UpdateVMT(ptr, ptr, ptr) #1
declare void @method(ptr addrspace(1))

; CHECK-LABEL: @registered(
; CHECK: %new = call ptr addrspace(1) @CJ_MCC_OnFinalizerCreated
; CHECK: %receiver = phi
; CHECK: call void @method(ptr addrspace(1) %receiver)
; CHECK: call void %{{.*}}(ptr addrspace(1) %receiver)
define void @registered(i1 %flag) gc "cangjie" {
entry:
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @B.ti, i32 8)
  br i1 %flag, label %register, label %join
register:
  %new = call ptr addrspace(1) @CJ_MCC_OnFinalizerCreated(ptr addrspace(1) %obj)
  br label %join
join:
  %receiver = phi ptr addrspace(1) [ %new, %register ], [ %obj, %entry ]
  %ti = load ptr, ptr addrspace(1) %receiver
  %fn = call ptr @llvm.cj.get.vtable.func(ptr %ti, i64 0, i64 0, ptr @A.ti), !IntroType !0, !objType !1
  call void %fn(ptr addrspace(1) %receiver)
  %placeholder = call ptr @llvm.cj.get.vtable.func(ptr %ti, i64 0, i64 1, ptr @A.ti), !IntroType !0, !objType !1
  call void %placeholder(ptr addrspace(1) %receiver)
  ret void
}

; CHECK-LABEL: @different(
; CHECK: call void %{{.*}}(ptr addrspace(1) %receiver)
define void @different(i1 %flag, ptr addrspace(1) %other) gc "cangjie" {
entry:
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @B.ti, i32 8)
  br i1 %flag, label %register, label %join
register:
  %new = call ptr addrspace(1) @CJ_MCC_OnFinalizerCreated(ptr addrspace(1) %other)
  br label %join
join:
  %receiver = phi ptr addrspace(1) [ %obj, %entry ], [ %new, %register ]
  %ti = load ptr, ptr addrspace(1) %receiver
  %fn = call ptr @llvm.cj.get.vtable.func(ptr %ti, i64 0, i64 0, ptr @A.ti), !IntroType !0, !objType !1
  call void %fn(ptr addrspace(1) %receiver)
  ret void
}

; CHECK-LABEL: @guarded(
; CHECK: pre:
; CHECK-NEXT: call void @CJ_MCC_UpdateVMT(ptr %ti, ptr @A.ti, ptr %ext)
; CHECK-NEXT: br label %loop
; CHECK: loop:
; CHECK-NOT: @CJ_MCC_UpdateVMT
; CHECK: conditional:
; CHECK-NEXT: call void @CJ_MCC_UpdateVMT(ptr %ti, ptr @B.ti, ptr %ext)
define void @guarded(ptr %ti, ptr %ext, i1 %enter, i1 %again) gc "cangjie" {
entry:
  br i1 %enter, label %pre, label %exit
pre:
  br label %loop
loop:
  call void @CJ_MCC_UpdateVMT(ptr %ti, ptr @A.ti, ptr %ext)
  br i1 %again, label %conditional, label %exit
conditional:
  call void @CJ_MCC_UpdateVMT(ptr %ti, ptr @B.ti, ptr %ext)
  br label %loop
exit:
  ret void
}

attributes #0 = { "CFileKlass" }
attributes #1 = { nounwind "cj-runtime" "gc-leaf-function" }
!0 = !{!"A"}
!1 = !{!"A.ti"}
