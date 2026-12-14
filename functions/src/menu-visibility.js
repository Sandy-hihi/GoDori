'use strict';
// 392차: 메뉴 노출 범위 (PC 포스 연동용). 메뉴 문서의 visibility 칸:
//   'both'(기본, 값이 없거나 이상해도 이것) = 패드·포스 둘 다 · 'pos' = 포스에만(손님 패드·손님 폰에 안 보이고 주문도 못 받음) · 'pad' = 패드에만
// 값이 없는 메뉴는 예전과 똑같이 동작한다(= 기존 매장·토스 연동 매장은 바뀌는 것이 없음).
function menuVisibility(m) {
  const v = m && typeof m === 'object' ? m.visibility : null;
  return v === 'pos' || v === 'pad' ? v : 'both';
}
// 손님 패드·손님 폰에 보이고 주문할 수 있는 메뉴인가
const padVisible = (m) => menuVisibility(m) !== 'pos';
// 포스 이름 (영수증·주방주문서용). 비면 메뉴 이름 그대로
function posNameOf(m) {
  const p = m && typeof m.posName === 'string' ? m.posName.trim() : '';
  return p || (m && typeof m.name === 'string' ? m.name : '');
}
module.exports = { menuVisibility, padVisible, posNameOf };
