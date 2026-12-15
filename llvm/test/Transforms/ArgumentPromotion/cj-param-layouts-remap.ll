; RUN: opt --opaque-pointers -passes=argpromotion -S < %s | FileCheck %s
;
; Verify ArgumentPromotion remaps both function-level and call-site
; !cj.param.layouts indices when promoting pointer arguments into 0 or multiple
; scalar arguments (P0-1).

%Pair = type { i64, i64 }
%HasRef = type { ptr addrspace(1) }

declare void @use(i64, ptr addrspace(1))

; Promoting %pair into 2 i64 args shifts %ref_agg from arg 1 -> arg 2 and drops
; arg 0's old layout entry.
; CHECK-LABEL: define internal void @promote_two(i64 %pair.0.val, i64 %pair.8.val, ptr addrspace(1) %ref_agg)
; CHECK-SAME: !cj.param.layouts ![[TWO_MD:[0-9]+]]
define internal void @promote_two(ptr %pair, ptr addrspace(1) %ref_agg) !cj.param.layouts !0 {
entry:
  %f0 = load i64, ptr %pair, align 8
  %p1 = getelementptr inbounds %Pair, ptr %pair, i64 0, i32 1
  %f1 = load i64, ptr %p1, align 8
  %sum = add i64 %f0, %f1
  call void @use(i64 %sum, ptr addrspace(1) %ref_agg)
  ret void
}

; Promoting unused %unused into 0 args shifts %ref_agg from arg 1 -> arg 0.
; CHECK-LABEL: define internal void @promote_zero(ptr addrspace(1) %ref_agg)
; CHECK-SAME: !cj.param.layouts ![[ZERO_MD:[0-9]+]]
define internal void @promote_zero(ptr %unused, ptr addrspace(1) %ref_agg) !cj.param.layouts !0 {
entry:
  call void @use(i64 0, ptr addrspace(1) %ref_agg)
  ret void
}

; CHECK-LABEL: define void @caller(
; CHECK: call void @promote_two(i64 %{{.*}}, i64 %{{.*}}, ptr addrspace(1) %r), !cj.param.layouts ![[TWO_MD]]
; CHECK: call void @promote_zero(ptr addrspace(1) %r), !cj.param.layouts ![[ZERO_MD]]
define void @caller(ptr addrspace(1) %r) {
entry:
  %a = alloca %Pair, align 8
  store i64 1, ptr %a, align 8
  %a1 = getelementptr inbounds %Pair, ptr %a, i64 0, i32 1
  store i64 2, ptr %a1, align 8
  call void @promote_two(ptr %a, ptr addrspace(1) %r), !cj.param.layouts !0
  call void @promote_zero(ptr %a, ptr addrspace(1) %r), !cj.param.layouts !0
  ret void
}

; CHECK-DAG: ![[TWO_MD]] = !{i32 2, %HasRef undef}
; CHECK-DAG: ![[ZERO_MD]] = !{i32 0, %HasRef undef}
!0 = !{i32 0, %Pair undef, i32 1, %HasRef undef}
