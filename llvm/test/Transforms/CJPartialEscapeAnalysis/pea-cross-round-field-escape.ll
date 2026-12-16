; RUN: opt -passes='cgscc(cj-pea,cj-pea),verify' -S %s | FileCheck %s
; RUN: opt -passes='cj-pea,verify' -cj-disable-partial-ea -S %s | FileCheck %s --check-prefix=FIRST
; RUN: opt -passes='cj-pea,function(mem2reg,simplifycfg),cj-pea,verify' -cj-disable-partial-ea -S %s | FileCheck %s --check-prefix=SECOND
;
; Reduced from fun73 in seed 1795013189. The first visit promotes LocalBox
; and the synchronous closure. On the next visit, the closure still exposes
; box.value to fun101, so Class60 must remain on the heap.

%TypeInfo = type { i8 }
%ObjLayout.Class60 = type {}
%ObjLayout.LocalBox = type { ptr addrspace(1) }
%ObjLayout.Closure = type { ptr, ptr, ptr addrspace(1) }
%LocalBox = type { ptr, ptr addrspace(1) }
%Closure = type { ptr, ptr, ptr, ptr addrspace(1) }

@Class60.ti = external global %TypeInfo, !RelatedType !0
@LocalBox.ti = external global %TypeInfo, !RelatedType !1
@Closure.ti = external global %TypeInfo, !RelatedType !2

declare ptr addrspace(1) @CJ_MCC_NewObject(ptr, i32)
declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))
declare void @llvm.cj.gcwrite.ref(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1))
; In the seed, fun101 captures this argument in a thread closure.
declare void @fun101(ptr addrspace(1))

define internal void @fun73_lambda(ptr addrspace(1) %env) gc "cangjie" {
  %slot = getelementptr inbounds %Closure, ptr addrspace(1) %env, i32 0, i32 3
  %box = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %env, ptr addrspace(1) %slot)
  %field = getelementptr inbounds %LocalBox, ptr addrspace(1) %box, i32 0, i32 1
  %value = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %box, ptr addrspace(1) %field)
  call void @fun101(ptr addrspace(1) %value)
  ret void
}

define void @fun73(i1 %blocked) gc "cangjie" {
; CHECK-LABEL: define void @fun73(
; CHECK-DAG: alloca { ptr, %ObjLayout.LocalBox }{{.*}}!ea_val
; CHECK-DAG: alloca { ptr, %ObjLayout.Closure }{{.*}}!ea_val
; CHECK: call {{.*}}@CJ_MCC_NewObject({{.*}}@Class60.ti
entry:
  br i1 %blocked, label %join, label %alloc

alloc:
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @Class60.ti, i32 8)
  br label %join

join:
  %v = phi ptr addrspace(1) [ %obj, %alloc ], [ null, %entry ]
  %box = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @LocalBox.ti, i32 16)
  %field = getelementptr inbounds %LocalBox, ptr addrspace(1) %box, i32 0, i32 1
  call void @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %box, ptr addrspace(1) %field)
  %env = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @Closure.ti, i32 32)
  %slot = getelementptr inbounds %Closure, ptr addrspace(1) %env, i32 0, i32 3
  call void @llvm.cj.gcwrite.ref(ptr addrspace(1) %box, ptr addrspace(1) %env, ptr addrspace(1) %slot)
  call void @fun73_lambda(ptr addrspace(1) %env)
  ret void
}

; The first visit promotes the box while the child can still reach a capture.
; Once the intervening passes remove that edge, the next visit can promote the
; child stored in the now-stack-allocated box.
; FIRST-LABEL: define void @promote_late_child(
; FIRST:       alloca { ptr, %ObjLayout.LocalBox }{{.*}}!ea_val
; FIRST:       call ptr addrspace(1) @CJ_MCC_NewObject(ptr @Class60.ti
; SECOND-LABEL: define void @promote_late_child(
; SECOND-DAG:   [[CHILD:%.*]] = alloca { ptr, %ObjLayout.Class60 }{{.*}}!ea_val
; SECOND-DAG:   alloca { ptr, %ObjLayout.LocalBox }{{.*}}!ea_val
; SECOND-NOT:   @CJ_MCC_NewObject
; SECOND:       [[REF:%.*]] = addrspacecast ptr [[CHILD]] to ptr addrspace(1)
; SECOND:       store ptr addrspace(1) [[REF]], ptr
; SECOND:       ret void
define void @promote_late_child() gc "cangjie" {
entry:
  %guard = alloca i1, align 1
  store i1 false, ptr %guard, align 1
  %box = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @LocalBox.ti, i32 16)
  %child = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @Class60.ti, i32 8)
  %field = getelementptr inbounds %LocalBox, ptr addrspace(1) %box, i32 0, i32 1
  call void @llvm.cj.gcwrite.ref(ptr addrspace(1) %child, ptr addrspace(1) %box, ptr addrspace(1) %field)
  %escapes = load i1, ptr %guard, align 1
  br i1 %escapes, label %capture, label %done

capture:
  call void @fun101(ptr addrspace(1) %child)
  br label %done

done:
  ret void
}

!0 = !{%ObjLayout.Class60 undef}
!1 = !{%ObjLayout.LocalBox undef}
!2 = !{%ObjLayout.Closure undef}
