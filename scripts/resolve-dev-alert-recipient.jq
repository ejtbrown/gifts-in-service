# Target only the Terraform-managed dev observability module.
def fail: error("Dev alert recipient could not be verified");
def one($items): if ($items|length)==1 then $items[0] else fail end;
def named($items; $address):
  one([$items[] | select(.address == $address)]);
def email:
  type=="string" and length<=254 and
  test("\\A[A-Za-z0-9._+%\\-]+@[A-Za-z0-9.\\-]+\\.[A-Za-z]{2,63}\\z");
if length != 1 then fail else .[0] end
| if (.format_version | type)!="string" or (.format_version|test("^1[.]")|not) then fail else . end
| named(.values.root_module.child_modules; "module.application")
| named(.child_modules; "module.application.module.observability")
| .resources as $r
| named($r; "module.application.module.observability.aws_sns_topic.alarms") as $topic
| named($r; "module.application.module.observability.aws_sns_topic_subscription.email") as $sub
| named($r; "module.application.module.observability.aws_budgets_budget.monthly") as $budget
| $topic.values.arn as $arn
| $sub.values.endpoint as $recipient
| one($budget.values.notification) as $notice
| if $topic.type=="aws_sns_topic" and $sub.type=="aws_sns_topic_subscription" and $budget.type=="aws_budgets_budget"
    and $topic.values.name=="gis-dev-alarms" and $budget.values.name=="gis-dev-monthly"
    and ($arn|type)=="string" and ($arn|endswith(":gis-dev-alarms"))
    and $sub.values.topic_arn==$arn and $sub.values.protocol=="email" and $sub.values.pending_confirmation==false
    and ($sub.values.id|type)=="string" and ($sub.values.id|startswith($arn+":"))
    and $notice.notification_type=="FORECASTED" and $notice.comparison_operator=="GREATER_THAN"
    and $notice.threshold==80 and $notice.threshold_type=="PERCENTAGE"
    and ($recipient|email) and $notice.subscriber_email_addresses==[$recipient]
  then $recipient else fail end
