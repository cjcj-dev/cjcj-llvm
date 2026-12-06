; RUN: opt -passes='simplifycfg<sink-common-insts>' -S < %s | FileCheck %s

; Sinking a call whose sret operand differs between predecessors creates a PHI
; operand. CJRewriteStatepoint never registers a PHI-based sret slot, so in a
; Cangjie GC function ref-bearing sret calls must not be sunk. Ref-free sret
; calls are still sunk.

%Ref = type { ptr addrspace(1), i64 }
%Prim = type { i64, i64 }

declare void @make.ref(ptr noalias sret(%Ref))
declare void @make.prim(ptr noalias sret(%Prim))
declare void @use2(ptr, ptr)

define void @ref_sret_not_sunk(i1 %c) gc "cangjie" {
; CHECK-LABEL: @ref_sret_not_sunk(
; CHECK-NOT: phi ptr
; CHECK: call void @make.ref(ptr noalias sret(%Ref) %a)
; CHECK: call void @make.ref(ptr noalias sret(%Ref) %b)
; CHECK-NOT: phi ptr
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
; CHECK: [[P:%.*]] = phi ptr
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
