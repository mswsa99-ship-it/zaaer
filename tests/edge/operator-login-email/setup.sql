insert into staff_profiles(id,organization_id,full_name,email,role,is_active,auth_user_id) values
 ('c1000000-0000-0000-0000-000000000051','00000000-0000-0000-0000-000000000001','موظف هدف','t51@test.local','supervisor',true,'d1000000-0000-0000-0000-000000000051'),
 ('c1000000-0000-0000-0000-000000000052','00000000-0000-0000-0000-000000000001','موظف ثان','t52@test.local','supervisor',true,'d1000000-0000-0000-0000-000000000052');
insert into auth.users(id,email,email_confirmed_at) values('d1000000-0000-0000-0000-000000000051','t51@test.local',now()),('d1000000-0000-0000-0000-000000000052','t52@test.local',now());
insert into platform_operators(auth_user_id,full_name) values('82000000-0000-0000-0000-000000000001','مشغل') on conflict do nothing;
set role authenticated;
select set_config('request.jwt.claim.sub','82000000-0000-0000-0000-000000000001',false), set_config('request.jwt.claims','{"sub":"82000000-0000-0000-0000-000000000001","email":"operator@example.test"}',false);
select fn_operator_enter('00000000-0000-0000-0000-000000000001');
