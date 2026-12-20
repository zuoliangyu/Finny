// 接口和模型标识参考 CC Switch 8cb37ad5 的 cn_official 预设。
// 保留站点、套餐差异，合并跨客户端别名。许可见 assets/CC-Switch-LICENSE.txt。
class AiPreset {
  const AiPreset(this.id, this.label, this.baseUrl, this.models, {this.chatPath});

  final String id;
  final String label;
  final String baseUrl;
  final List<String> models;

  /// 与首选接口同一站点、同一套餐的 Chat 路径，不能指定另一域名。
  final String? chatPath;

  static AiPreset? find(String id) => aiPresets.where((p) => p.id == id).firstOrNull;
}

const _kimi = ['kimi-k3.1-pro', 'kimi-k3.1-pro-highspeed', 'kimi-k3'];
const _kimiCode = ['kimi-for-coding', 'kimi-for-coding-highspeed', 'k3.1-pro', 'k3.1-pro-highspeed'];
const _glm = ['glm-5.4', 'glm-5.3', 'glm-5.3-flash'];
const _qwen = ['qwen3.8-max', 'qwen3.8-flash', 'qwen3.7-plus', 'qwen3.8-2.4t-a95b', 'qwen3.8-27b'];
const _qwenCode = ['qwen3.7-plus', 'qwen3.6-plus', 'qwen3-coder-plus'];
const _qwenPlan = ['qwen4-max', 'qwen3.8-max', 'qwen3.8-flash', 'qwen3.7-plus'];
const _minimax = ['MiniMax-M4', 'MiniMax-M3.1-Flash'];
const _step = ['step-5', 'step-3.7-flash'];
const _stepPlan = [..._step, 'step-3.5-flash-2603', 'step-3.5-flash'];
const _mimo = ['mimo-v2.6-pro', 'mimo-v2.6-flash'];
const _ark = ['ark-code-latest'];
const _kat = ['kat-coder-pro-v2.5'];
const _tokenHub = [
  'hy4-preview', 'hy3', 'deepseek-v4-flash-202605', 'deepseek/deepseek-v4-flash-vision-exp',
  'deepseek-v4-flash-0731', 'deepseek-v4-flash', 'glm-5.3-flash', 'glm-5.3', 'glm-5.2',
  'glm-5.1', 'glm-5v-turbo', 'glm-5-turbo', 'glm-5', 'kimi-k2.7-code-highspeed',
  'kimi-k3', 'kimi-k2.7-code', 'kimi-k2.6', 'kimi-k2.5', 'minimax-m3', 'minimax-m2.7', 'mimo-v2.5-pro',
];
const _enterprise = [
  'auto', 'glm-5.3', 'glm-5.2', 'minimax-m3', 'kimi-k2.7-code', 'kimi-k2.7-code-highspeed',
  'deepseek-v4-flash', 'deepseek-v4-flash-0731', 'deepseek-v4-flash-202605',
];
const _tcIntl = 'https://tokenhub-intl.tencentcloudmaas.com/plan/anthropic/v1';
const _tcEnterprise = 'https://tokenhub.tencentmaas.com/plan/anthropic/v1';
const _tcChat = '/plan/v3';
const _qwenChat = '/compatible-mode/v1';
const _glmChat = '/api/coding/paas/v4';
const _katChat = '/api/gateway/v1/endpoints';

const aiPresets = <AiPreset>[
  AiPreset('deepseek', 'DeepSeek 深度求索', 'https://api.deepseek.com/anthropic/v1',
      ['deepseek-flash', 'deepseek-v4-flash', 'deepseek-chat'], chatPath: '/v1'),
  AiPreset('kimi', 'Kimi 月之暗面', 'https://api.moonshot.cn/anthropic/v1', _kimi, chatPath: '/v1'),
  AiPreset('kimi-intl', 'Kimi 国际站', 'https://api.moonshot.ai/anthropic/v1', _kimi, chatPath: '/v1'),
  AiPreset('kimi-code', 'Kimi For Coding', 'https://api.kimi.com/coding/v1', _kimiCode),
  AiPreset('kimi-code-intl', 'Kimi For Coding 国际站', 'https://api.kimi.ai/coding/v1', _kimiCode),
  AiPreset('zhipu', '智谱 GLM · BigModel', 'https://open.bigmodel.cn/api/anthropic/v1',
      [..._glm, 'glm-5-turbo'], chatPath: _glmChat),
  AiPreset('zhipu-intl', '智谱 GLM · Z.ai 国际站', 'https://api.z.ai/api/anthropic/v1', _glm, chatPath: _glmChat),
  AiPreset('qwen', '千问 AI 平台', 'https://maas.qianwenaiapi.com/apps/anthropic/v1',
      _qwen, chatPath: _qwenChat),
  AiPreset('qwen-dashscope', '通义千问 · 阿里云百炼', 'https://dashscope.aliyuncs.com/apps/anthropic/v1',
      _qwen, chatPath: _qwenChat),
  AiPreset('qwen-coding', '千问 Coding Plan', 'https://coding.dashscope.aliyuncs.com/apps/anthropic/v1',
      _qwenCode, chatPath: '/v1'),
  AiPreset('qwen-token', '千问 Token Plan', 'https://token-plan.maas.qianwenaiapi.com/apps/anthropic/v1',
      _qwenPlan, chatPath: _qwenChat),
  AiPreset('qwencloud', '千问 QwenCloud 国际站', 'https://ap-southeast-1.maas.qwencloudapi.com/apps/anthropic/v1',
      [..._qwen, 'qwen3.7-max'], chatPath: _qwenChat),
  AiPreset('qwencloud-coding', 'QwenCloud For Coding', 'https://coding-intl.dashscope.aliyuncs.com/apps/anthropic/v1',
      _qwenCode, chatPath: '/v1'),
  AiPreset('qwencloud-token', 'QwenCloud Token Plan', 'https://token-plan.maas.qwencloudapi.com/apps/anthropic/v1',
      [..._qwenPlan, 'qwen3.7-max'], chatPath: _qwenChat),
  AiPreset('minimax-payg', 'MiniMax 按量', 'https://api.minimax.cn/anthropic/v1', _minimax, chatPath: '/v1'),
  AiPreset('minimax-payg-intl', 'MiniMax 按量国际站', 'https://api.minimax.io/anthropic/v1', _minimax, chatPath: '/v1'),
  AiPreset('minimax', 'MiniMax Token Plan', 'https://api.minimax.cn/anthropic/v1',
      [..._minimax, 'DeepSeek-Flash'], chatPath: '/v1'),
  AiPreset('minimax-intl', 'MiniMax Token Plan 国际站', 'https://api.minimax.io/anthropic/v1',
      [..._minimax, 'DeepSeek-Flash'], chatPath: '/v1'),
  AiPreset('mimo', '小米 MiMo', 'https://api.xiaomimimo.com/anthropic/v1',
      [..._mimo, 'mimo-v2.6-pro-ultraspeed'], chatPath: '/v1'),
  AiPreset('mimo-token', '小米 MiMo Token Plan', 'https://token-plan-cn.xiaomimimo.com/anthropic/v1',
      _mimo, chatPath: '/v1'),
  AiPreset('doubao', '火山方舟 · 豆包', 'https://ark.cn-beijing.volces.com/api/compatible/v1',
      ['doubao-seed-2-1-pro-260915'], chatPath: '/api/v3'),
  AiPreset('volc-agent', '火山 Agent Plan', 'https://ark.cn-beijing.volces.com/api/plan/v1',
      _ark, chatPath: '/api/plan/v3'),
  AiPreset('volc-coding', '火山 Coding Plan', 'https://ark.cn-beijing.volces.com/api/coding/v1',
      _ark, chatPath: '/api/coding/v3'),
  AiPreset('byteplus', '火山 BytePlus', 'https://ark.ap-southeast.bytepluses.com/api/coding/v1',
      _ark, chatPath: '/api/coding/v3'),
  AiPreset('tencent', '腾讯混元 · TokenHub', 'https://tokenhub.tencentmaas.com/v1',
      [..._tokenHub, 'hy3-preview']),
  AiPreset('tencent-intl', '腾讯混元 · TokenHub 国际站', 'https://tokenhub-intl.tencentcloudmaas.com/v1',
      [..._tokenHub, 'deepseek-v3.2']),
  AiPreset('tencent-token', '腾讯 Token Plan', 'https://api.lkeap.cloud.tencent.com/plan/anthropic/v1',
      ['tc-code-latest', 'deepseek-v4-flash-202605', 'minimax-m2.7', 'glm-5', 'glm-5.1',
       'glm-5.2', 'hy3', 'hy3-preview'], chatPath: _tcChat),
  AiPreset('tencent-token-intl', '腾讯 Token Plan 国际站', _tcIntl,
      ['auto', 'glm-5.2', 'kimi-k2.6', 'deepseek-v4-flash-202605', 'minimax-m3'], chatPath: _tcChat),
  AiPreset('tencent-pro', '腾讯 Token Plan 企业 Pro', _tcEnterprise,
      [..._enterprise, 'glm-5', 'glm-5.1', 'glm-5-turbo', 'kimi-k2.6'], chatPath: _tcChat),
  AiPreset('tencent-pro-intl', '腾讯 Token Plan 企业 Pro 国际站', _tcIntl, _enterprise, chatPath: _tcChat),
  AiPreset('tencent-lite', '腾讯 Token Plan 企业 Lite', _tcEnterprise, ['auto'], chatPath: _tcChat),
  AiPreset('tencent-lite-intl', '腾讯 Token Plan 企业 Lite 国际站', _tcIntl, ['auto'], chatPath: _tcChat),
  AiPreset('baidu', '百度千帆 · 按量', 'https://qianfan.baidubce.com/v2', ['deepseek-v4-flash']),
  AiPreset('baidu-coding', '百度千帆 Coding Plan', 'https://qianfan.baidubce.com/anthropic/coding/v1',
      ['qianfan-code-latest'], chatPath: '/v2/coding'),
  AiPreset('baidu-token', '百度千帆 Token Plan', 'https://qianfan.baidubce.com/anthropic/tokenplan/personal/v1',
      ['deepseek-v4-flash', 'deepseek-v4-flash-0731', 'glm-5.2', 'glm-5.1', 'kimi-k2.6'],
      chatPath: '/v2/tokenplan/personal'),
  AiPreset('stepfun-api', '阶跃星辰 StepFun API', 'https://api.stepfun.com/v1', _step),
  AiPreset('stepfun-api-intl', '阶跃星辰 StepFun API 国际站', 'https://api.stepfun.ai/v1', _step),
  AiPreset('stepfun', '阶跃星辰 Step Plan', 'https://api.stepfun.com/step_plan/v1', _stepPlan),
  AiPreset('stepfun-intl', '阶跃星辰 Step Plan 国际站', 'https://api.stepfun.ai/step_plan/v1', _stepPlan),
  AiPreset('astron', '讯飞星火 Astron MaaS', 'https://maas-api.cn-huabei-1.xf-yun.com/anthropic/v1',
      ['spark-x2.6'], chatPath: '/v2'),
  AiPreset('astron-code', '讯飞星火 Coding Plan', 'https://maas-coding-api.cn-huabei-1.xf-yun.com/anthropic/v1',
      ['astron-code-latest'], chatPath: '/v2'),
  AiPreset('streamlake', '快手万擎 StreamLake',
      'https://wanqing.streamlakeapi.com/api/gateway/v1/endpoints/kat-coder-pro-v2.5/claude-code-proxy/v1',
      _kat, chatPath: _katChat),
  AiPreset('streamlake-intl', '快手万擎 StreamLake 国际站',
      'https://vanchin.streamlake.ai/api/gateway/v1/endpoints/kat-coder-pro-v2.5/claude-code-proxy/v1',
      _kat, chatPath: _katChat),
  AiPreset('longcat', '美团 LongCat', 'https://api.longcat.chat/anthropic/v1', ['LongCat-2.5'],
      chatPath: '/openai/v1'),
  AiPreset('teleai', '天翼星辰 XingChenAGI', 'https://api-maas.teleai.com.cn/v1', ['Xing4.1-Preview']),
  AiPreset('bailing', '蚂蚁百灵 BaiLing', 'https://api.ant-ling.com/anthropic/v1',
      ['Ling-2.6-1T'], chatPath: '/v1'),
  AiPreset('siliconflow', '硅基流动 SiliconFlow', 'https://api.siliconflow.cn/v1',
      ['deepseek-ai/DeepSeek-V4-Flash']),
  AiPreset('siliconflow-intl', '硅基流动 SiliconFlow 国际站', 'https://api.siliconflow.com/v1',
      ['MiniMaxAI/MiniMax-M3']),
  AiPreset('modelscope', '魔搭 ModelScope', 'https://api-inference.modelscope.cn/v1', ['ZhipuAI/GLM-5.2']),
  AiPreset('openai', 'OpenAI GPT', 'https://api.openai.com/v1', ['gpt-6.2-sol', 'gpt-6.3-astra', 'gpt-6-luna']),
];
