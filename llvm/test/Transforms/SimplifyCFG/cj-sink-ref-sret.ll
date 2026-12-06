; RUN: opt -passes='simplifycfg<sink-common-insts>' -S < %s | FileCheck %s

; Sinking calls with different sret slots merges the slots through a PHI,
; which can fold to a select. CJRewriteStatepoint cannot register the merged
; slot. Ref-free sret calls and calls that share a ref-bearing sret slot can
; still be sunk.

%Ref = type { ptr addrspace(1), i64 }
%Prim = type { i64, i64 }

declare void @make.ref(ptr noalias sret(%Ref))
declare void @make.ref.with_value(ptr noalias sret(%Ref), i64)
declare void @make.prim(ptr noalias sret(%Prim))
declare void @use2(ptr, ptr)

define void @ref_sret_not_sunk(i1 %c) gc "cangjie" {
; CHECK-LABEL: @ref_sret_not_sunk(
; CHECK-NOT: phi ptr
; CHECK-NOT: select
; CHECK: call void @make.ref(ptr noalias sret(%Ref) %a)
; CHECK-NOT: phi ptr
; CHECK-NOT: select
; CHECK: call void @make.ref(ptr noalias sret(%Ref) %b)
; CHECK-NOT: phi ptr
; CHECK-NOT: select
; CHECK: ret void
entry:
  %a = alloca %Ref, align 8
  %b = alloca %Ref, align 8
  br i1 %c, label %left, label %right
left:
  call void @make.ref(ptr noalias sret(%Ref) %a)
  br label %end
right:
  call void @make.ref(ptr noalias sret(%Ref) %b)
  br label %end
end:
  call void @use2(ptr %a, ptr %b)
  ret void
}

define void @prim_sret_sunk(i1 %c) gc "cangjie" {
; CHECK-LABEL: @prim_sret_sunk(
; CHECK-NOT: call void @make.prim
; CHECK: [[P:%.*]] = select i1 %c, ptr %a, ptr %b
; CHECK-NEXT: call void @make.prim(ptr noalias sret(%Prim) [[P]])
; CHECK-NOT: call void @make.prim
; CHECK: ret void
entry:
  %a = alloca %Prim, align 8
  %b = alloca %Prim, align 8
  br i1 %c, label %left, label %right
left:
  call void @make.prim(ptr noalias sret(%Prim) %a)
  br label %end
right:
  call void @make.prim(ptr noalias sret(%Prim) %b)
  br label %end
end:
  call void @use2(ptr %a, ptr %b)
  ret void
}

define void @ref_sret_identical_sunk(i1 %c, i64 %x, i64 %y) gc "cangjie" {
; CHECK-LABEL: @ref_sret_identical_sunk(
; CHECK-NOT: call void @make.ref.with_value
; CHECK: [[VALUE:%.*]] = select i1 %c, i64 %x, i64 %y
; CHECK-NEXT: call void @make.ref.with_value(ptr noalias sret(%Ref) %same, i64 [[VALUE]])
; CHECK-NOT: call void @make.ref.with_value
; CHECK: ret void
entry:
  %same = alloca %Ref, align 8
  br i1 %c, label %left, label %right
left:
  call void @make.ref.with_value(ptr noalias sret(%Ref) %same, i64 %x)
  br label %end
right:
  call void @make.ref.with_value(ptr noalias sret(%Ref) %same, i64 %y)
  br label %end
end:
  ret void
}
