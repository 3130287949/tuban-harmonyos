import { http } from '@kit.NetworkKit';
import { ChatMessage, LlmConfig } from '../model/Models';

interface ChatRequestBody {
  model: string;
  messages: ChatMessage[];
  temperature: number;
  stream: boolean;
}

interface ChatResponseMessage {
  role?: string;
  content?: string;
}

interface ChatChoice {
  index?: number;
  message?: ChatResponseMessage;
  finish_reason?: string;
}

interface ChatResponseBody {
  choices?: ChatChoice[];
  error?: ChatResponseError;
}

interface ChatResponseError {
  message?: string;
  type?: string;
  code?: string;
}

/** LLM 调用异常（带可读信息，便于界面提示与降级判断） */
export class LlmError extends Error {
  code: string;

  constructor(message: string, code: string) {
    super(message);
    this.code = code;
    this.name = 'LlmError';
  }
}

/**
 * OpenAI 兼容 Chat Completions 客户端。
 * 仅依赖 @kit.NetworkKit，不引入第三方 SDK，便于离线降级与课堂演示。
 */
export class LlmService {
  /** 单次请求读超时（毫秒） */
  static readonly READ_TIMEOUT: number = 15000;
  static readonly CONNECT_TIMEOUT: number = 6000;

  static isConfigured(config: LlmConfig): boolean {
    return config.apiKey.trim().length > 0 && config.baseUrl.trim().length > 0 && config.model.trim().length > 0;
  }

  /** 规范化 Base URL：去掉末尾斜杠，缺省补 /chat/completions */
  static buildEndpoint(baseUrl: string): string {
    let url = baseUrl.trim();
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    if (url.endsWith('/chat/completions')) {
      return url;
    }
    if (url.endsWith('/v1') || url.endsWith('/v4') || url.endsWith('/api/v3')) {
      return url + '/chat/completions';
    }
    return url + '/v1/chat/completions';
  }

  /** 发起一次对话补全，返回助手回复文本 */
  static async chat(config: LlmConfig, messages: ChatMessage[], temperature: number = 0.2): Promise<string> {
    if (!LlmService.isConfigured(config)) {
      throw new LlmError('尚未配置模型 API Key', 'NOT_CONFIGURED');
    }
    const client = http.createHttp();
    const body: ChatRequestBody = {
      model: config.model.trim(),
      messages: messages,
      temperature: temperature,
      stream: false
    };
    const headers: Record<string, string> = {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer ' + config.apiKey.trim()
    };
    try {
      const response = await client.request(LlmService.buildEndpoint(config.baseUrl), {
        method: http.RequestMethod.POST,
        header: headers,
        extraData: JSON.stringify(body),
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: LlmService.CONNECT_TIMEOUT,
        readTimeout: LlmService.READ_TIMEOUT
      });
      const text: string = typeof response.result === 'string' ? response.result : JSON.stringify(response.result);
      if (response.responseCode !== 200) {
        let detail = 'HTTP ' + response.responseCode;
        try {
          const errBody = JSON.parse(text) as ChatResponseBody;
          if (errBody.error !== undefined && errBody.error.message !== undefined) {
            detail = detail + ' · ' + errBody.error.message;
          }
        } catch (e) {
          // 响应不是 JSON，保留状态码
        }
        throw new LlmError(detail, response.responseCode === 401 ? 'AUTH' : 'HTTP');
      }
      const data = JSON.parse(text) as ChatResponseBody;
      if (data.choices === undefined || data.choices.length === 0) {
        throw new LlmError('模型未返回候选结果', 'EMPTY');
      }
      const msg = data.choices[0].message;
      if (msg === undefined || msg.content === undefined || msg.content.length === 0) {
        throw new LlmError('模型返回内容为空', 'EMPTY');
      }
      return msg.content;
    } catch (e) {
      if (e instanceof LlmError) {
        throw e as LlmError;
      }
      const err = e as Error;
      throw new LlmError('网络请求失败：' + (err.message !== undefined ? err.message : '未知错误'), 'NETWORK');
    } finally {
      client.destroy();
    }
  }

  /** 去掉 Markdown 代码块包裹后解析 JSON */
  static extractJson(raw: string): string {
    let text = raw.trim();
    if (text.startsWith('```')) {
      const firstNewline = text.indexOf('\n');
      if (firstNewline >= 0) {
        text = text.substring(firstNewline + 1);
      }
      if (text.endsWith('```')) {
        text = text.substring(0, text.length - 3);
      }
    }
    const start = text.indexOf('{');
    const end = text.lastIndexOf('}');
    if (start >= 0 && end > start) {
      text = text.substring(start, end + 1);
    }
    return text.trim();
  }

  /** 连通性测试：返回模型回复或抛出 LlmError */
  static async testConnection(config: LlmConfig): Promise<string> {
    const messages: ChatMessage[] = [
      { role: 'user', content: '请只回复两个字：可用' }
    ];
    return await LlmService.chat(config, messages, 0);
  }
}
