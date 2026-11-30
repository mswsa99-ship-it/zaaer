import {test,expect} from './fixtures';
test('operator inside a hotel sees the login e-mail state of a linked staff member',async({page,go})=>{
 await go('/platform/login');await page.getByRole('button',{name:'مشغّل المنصة (عرض تجريبي)'}).click();await expect(page).toHaveURL(/#\/platform$/);
 await page.locator('[data-testid=operator-enter]:visible').first().click();
 await expect(page).not.toHaveURL(/#\/platform$/);
 await go('/admin/staff');
 const cards=page.getByTestId('staff-card');await expect(cards.first()).toBeVisible();
 let found=false;
 for(let i=0;i<await cards.count()&&!found;i++){
  const edit=cards.nth(i).getByRole('button',{name:/تعديل/}).first();
  if(!(await edit.count()))continue;
  await edit.click();
  if(await page.getByTestId('operator-login-email').count()){found=true;break;}
  await page.keyboard.press('Escape');
 }
 expect(found).toBe(true);
 await expect(page.getByTestId('login-email-state')).toHaveAttribute('data-in-sync','1');
 await expect(page.getByTestId('operator-email-change')).toBeDisabled();
 await page.getByTestId('operator-new-email').fill('new.login@example.com');
 await expect(page.getByTestId('operator-email-change')).toBeEnabled();
 await page.screenshot({path:'/tmp/op-pixels/op-login-email.png'});
});

async function openLinkedEdit(page: any, go: any) {
 await go('/platform/login');await page.getByRole('button',{name:'مشغّل المنصة (عرض تجريبي)'}).click();
 await page.locator('[data-testid=operator-enter]:visible').first().click();
 await expect(page).not.toHaveURL(/#\/platform$/);
 await go('/admin/staff');
 const cards=page.getByTestId('staff-card');await expect(cards.first()).toBeVisible();
 for(let i=0;i<await cards.count();i++){
  const edit=cards.nth(i).getByRole('button',{name:/تعديل/}).first();
  if(!(await edit.count()))continue;
  await edit.click();
  if(await page.getByTestId('operator-login-email').count())return;
  await page.keyboard.press('Escape');
 }
 throw new Error('no linked staff edit dialog');
}
test('drift: a failed Auth write shows both addresses; repair needs a confirm; cancel changes nothing; confirm repairs',async({page,go})=>{
 await openLinkedEdit(page,go);
 const panel=page.getByTestId('operator-login-email');
 await page.getByTestId('operator-new-email').fill('drift.new@example.com');
 await page.getByTestId('operator-email-change').click();
 await expect(page.getByTestId('login-email-state')).toHaveAttribute('data-in-sync','0');
 await expect(panel).toContainText('drift.new@example.com');
 await page.screenshot({path:'/tmp/op-pixels/op-drift-desktop.png'});
 await page.getByTestId('operator-email-repair').click();
 await expect(page.getByTestId('operator-email-repair-confirm')).toBeVisible();
 await page.screenshot({path:'/tmp/op-pixels/op-confirm-desktop.png'});
 await page.getByRole('button',{name:'إلغاء'}).first().click();
 await expect(page.getByTestId('operator-email-repair-confirm')).toHaveCount(0);
 await expect(page.getByTestId('login-email-state')).toHaveAttribute('data-in-sync','0');
 await page.getByTestId('operator-email-repair').click();
 await page.getByTestId('operator-email-repair-force').click();
 await expect(page.getByTestId('login-email-state')).toHaveAttribute('data-in-sync','1');
});
test('the UI offers no forced repair before the confirm step',async({page,go})=>{
 await openLinkedEdit(page,go);
 await page.getByTestId('operator-new-email').fill('drift.second@example.com');
 await page.getByTestId('operator-email-change').click();
 await expect(page.getByTestId('login-email-state')).toHaveAttribute('data-in-sync','0');
 await expect(page.getByTestId('operator-email-repair-force')).toHaveCount(0);
});
test('mobile 390: drift and confirm are readable and contained',async({page,go})=>{
 await page.setViewportSize({width:390,height:844});
 await openLinkedEdit(page,go);
 await page.getByTestId('operator-new-email').fill('drift.mobile.very.long.address.for.layout@example-long-domain.com');
 await page.getByTestId('operator-email-change').click();
 await page.getByTestId('operator-email-repair').click();
 await expect(page.getByTestId('operator-email-repair-confirm')).toBeVisible();
 await page.getByTestId('operator-email-repair-confirm').scrollIntoViewIfNeeded();
 expect(await page.evaluate(()=>document.documentElement.scrollWidth)).toBeLessThanOrEqual(390);
 await page.screenshot({path:'/tmp/op-pixels/op-confirm-390.png'});
});

test('the dialog shows the new profile e-mail after a change and its save/cancel are reachable by vertical scroll',async({page,go})=>{
 await openLinkedEdit(page,go);
 await page.getByTestId('operator-new-email').fill('fresh.addr@example.com');
 await page.getByTestId('operator-email-change').click();
 await expect(page.getByRole('dialog').locator('input[disabled]').first()).toHaveValue('fresh.addr@example.com');
 const save=page.getByRole('button',{name:'حفظ التعديل'});
 await save.scrollIntoViewIfNeeded();
 const box=await save.boundingBox();const vp=page.viewportSize()!;
 expect(box!.y+box!.height).toBeLessThanOrEqual(vp.height);
 await page.screenshot({path:'/tmp/op-pixels/op-scroll-bottom.png'});
});

test('enter and leave a hotel: the operator lands in the hotel, leaving returns to the registry and drops the hotel scope',async({page,go})=>{
 await go('/platform/login');await page.getByRole('button',{name:'مشغّل المنصة (عرض تجريبي)'}).click();
 await expect(page).toHaveURL(/#\/platform$/);
 await page.locator('[data-testid=operator-enter]:visible').first().click();
 await expect(page).not.toHaveURL(/#\/platform$/);
 await expect(page.getByRole('button',{name:'العودة للمنصة'})).toBeVisible();
 expect(await page.evaluate(()=>!!sessionStorage.getItem('roomai.operatorEntry'))).toBe(true);
 await page.screenshot({path:'/tmp/op-pixels/op-entered.png'});
 await page.getByRole('button',{name:'العودة للمنصة'}).click();
 await expect(page).toHaveURL(/#\/platform$/);
 expect(await page.evaluate(()=>sessionStorage.getItem('roomai.operatorEntry'))).toBeNull();
 await page.screenshot({path:'/tmp/op-pixels/op-left.png'});
 await go('/admin/staff');
 await expect(page.getByTestId('staff-card')).toHaveCount(0);
});
