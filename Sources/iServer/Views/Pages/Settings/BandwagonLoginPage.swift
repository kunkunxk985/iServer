import Foundation

enum BandwagonVerification: String, Equatable {
    case email, authenticator, security, continueLogin

    var usesCode: Bool { self == .email || self == .authenticator }

    var title: String {
        switch self {
        case .email: "验证邮箱"
        case .authenticator: "两步验证"
        case .security: "安全验证"
        case .continueLogin: "继续登录"
        }
    }

    var guidance: String {
        switch self {
        case .email: "请输入 Bandwagon 发送到你邮箱的验证码。"
        case .authenticator: "请输入身份验证器中的动态验证码。"
        case .security: "请完成下方官网的安全检查。如果页面显示登录按钮，请点按它继续。"
        case .continueLogin: "请在下方完成官网登录。登录成功后会自动继续。"
        }
    }
}

/// Only the form state travels back from WebKit. The code is never part of a
/// published state, model, diagnostic record or persisted connection.
enum BandwagonCodeStatus: Equatable {
    case waiting, available, checking, invalid, expired, webpage, review

    var acceptsInput: Bool { self == .available || self == .invalid }
}

/// A snapshot never contains form values, error text, HTML, cookies or a response body.
/// A challenge wins even when the page also renders an authenticated navigation bar.
enum BandwagonLoginPage: Equatable {
    case verification(BandwagonVerification)
    case login(rejected: Bool, captcha: Bool)
    case account
    case services(exportAvailable: Bool, hasRows: Bool)
    case unknown

    init(_ flags: [String: Any], returnedFromCode: Bool = false) {
        func flag(_ key: String) -> Bool { flags[key] as? Bool == true }
        if flag("email") {
            self = .verification(.email)
        } else if flag("twoFactor") {
            self = .verification(.authenticator)
        } else if flag("login") {
            self = .login(rejected: flag("rejected"), captcha: flag("captcha"))
        } else if flag("captcha") {
            self = .verification(.security)
        } else if flag("services") {
            self = .services(exportAvailable: flag("exportAvailable"), hasRows: flag("hasRows"))
        } else if flag("account") || (returnedFromCode && flag("clientHome")) {
            self = .account
        } else {
            self = .unknown
        }
    }
}

/// Run in WebKit's isolated client world. Inspection is synchronous and read-only.
/// Each action rechecks its own preconditions in the same JS turn as the action.
enum BandwagonLoginDocument {
    private static let snapshot = #"""
    // Named controls (e.g. <input name="action">) can shadow form properties.
    const formValue = (form, name) => Object.getOwnPropertyDescriptor(HTMLFormElement.prototype, name).get.call(form);
    const shown = el => el && !el.closest('[hidden], [inert]') && el.getClientRects().length > 0
        && getComputedStyle(el).visibility === 'visible';
    const visible = selector => Array.from(document.querySelectorAll(selector)).filter(shown);
    const inputs = visible('input:not([type="hidden"])');
    const user = inputs.find(el => el.matches('[name="username" i], [type="email"], [autocomplete="username"]'));
    const pass = inputs.find(el => el.type === 'password' && el.form && el.form === user?.form);
    const login = !!(user && pass);
    const heading = visible('h1, h2, h3, legend, [role="heading"], .panel-title').map(el => el.innerText).join(' ');
    const body = document.body?.innerText || '';
    const alert = visible('.alert-danger, .alert-error, .errorbox, [role="alert"], .logincontainer .alert')
        .map(el => el.innerText).join(' ');
    const captcha = /just a moment|attention required|checking your browser/i.test(document.title)
        || visible('#challenge-running, #challenge-stage, #cf-please-wait, .cf-turnstile, .g-recaptcha, .h-captcha, iframe[src*="challenges.cloudflare.com"], iframe[src*="recaptcha"], iframe[src*="hcaptcha"], img[src*="verifyimage"]').length > 0
        || /captcha|security image|图形验证/i.test(alert);
    const dashboardHeading = /welcome back|your active products|my (?:products|services)|account overview|client area home|账户概览/i.test(heading);
    const listHeading = /manage services|my (?:products|services)|我的服务/i.test(heading);
    const codeFields = inputs.filter(el => el !== pass && el !== user
        && /^(text|tel|number|password)$/i.test(el.type)
        && !el.closest('[role="search"]') && !/^(q|query|search|keyword|domain|postcode|zip)$/i.test(el.name));
    const namedCode = codeFields.some(el => {
        const name = [el.id, el.name, el.autocomplete, el.placeholder, el.getAttribute('aria-label')].join(' ');
        return /one-time-code|(?:^|[^a-z])(key|code|pin|token)(?:[^a-z]|$)|otp|2fa|twofa|security.?code|device.?(challenge|code|verif)|verif(y|ication)|email.?code|auth.?code|验证码/i.test(name)
            && !/captcha|verifyimage/i.test(name);
    });
    const emailText = /device verification|new device detected|verify (?:this|your|the) device|e-?mail verification|verify your (?:email|identity)|sent.{0,60}(?:email|inbox)|(?:email|inbox).{0,50}code|设备验证|验证设备|邮箱验证|邮件.{0,12}验证码/i;
    const codeText = /verification code|two[- ]?(?:factor|step)|second factor|authenticator|one[- ]time (?:password|code)|security code|login verification|两步验证|双重认证|动态口令|安全码|验证码/i;
    const title = heading + ' ' + document.title;
    const headingChallenge = emailText.test(heading) || codeText.test(heading);
    const prompt = emailText.test(body) || codeText.test(body);
    const challengeHint = headingChallenge || (!login && !dashboardHeading && !listHeading && (emailText.test(document.title) || codeText.test(document.title)))
        || (codeFields.length > 0 && (namedCode || prompt) && !captcha)
        || (namedCode && prompt) || (!login && emailText.test(body) && codeText.test(body));
    const links = visible('a[href]');
    const logout = links.some(el => /\/logout(?:\.php)?(?:[/?#]|$)/i.test(el.href) || /^log\s*out$/i.test(el.innerText.trim()));
    const path = location.pathname;
    const onList = /^\/services\/?$/i.test(path)
        || (/\/clientarea\.php$/i.test(path) && new URL(location.href).searchParams.get('action') === 'products');
    const hasRows = visible('table tbody tr').some(row => row.querySelectorAll('td').length > 1);
    const exports = visible('a[href], button, input[type="submit"], input[type="button"]');
    const exportControl = exports.find(el => {
        const label = (el.innerText || el.getAttribute('value') || el.title || '').trim();
        return /export (?:all )?services|export.*(?:private )?api keys|导出.*(?:服务|密钥)/i.test(label)
            || (el.tagName === 'A' && /\/services\/export|export.*api|api.*export/i.test(el.pathname));
    });
    const services = onList && (!!exportControl || (/manage services|my (?:products|services)|我的服务/i.test(title)
        && (hasRows || logout || /back to client area/i.test(body))));
    // The classic client area puts Services inside a collapsed menu. Its
    // personalized header can also be present *before* device verification.
    const internalLinks = Array.from(document.querySelectorAll('a[href]')).filter(el => el.origin === location.origin);
    const servicesLink = internalLinks.some(el => /\/services\/?$/i.test(el.pathname)
        || /[?&]action=products(?:&|$)/i.test(el.search));
    const accountPanel = visible('.client-home-panels, .client-home-cards, .tiles .tile, .clientarea-home').length > 0;
    const copy = body.replace(/\s+/g, ' ');
    const welcome = /\bwelcome\s*:\s*\S/i.test(copy);
    const hello = /\bhello\s*,\s*\S/i.test(copy);
    const signedInHeader = logout || (welcome && hello && /\blog\s*out\b/i.test(copy));
    const summary = /\byour (?:details|active products|active services|account summary)|\b(?:unpaid|overdue) invoices|\b(?:recent|active) support tickets|\baccount (?:overview|statistics)|\bquick shortcuts|\b\d+\s+(?:active )?services\b/i.test(copy);
    const homeRoute = /^\/(?:clientarea(?:\.php)?|index\.php)?\/?$/i.test(path)
        && !new URL(location.href).searchParams.has('action');
    const account = !onList && signedInHeader && (dashboardHeading || (servicesLink && accountPanel)
        || ((hello || welcome) && summary && (homeRoute || servicesLink)));
    // A sparse legacy landing page is accepted only after a new 2xx document
    // follows an explicit code submission. The navigation bar alone never suffices.
    const clientHome = homeRoute && signedInHeader && welcome && hello
        && (servicesLink || /\bclient area\b/i.test(copy));
    // A dashboard may advertise 2FA settings; an actual challenge always wins.
    const challenge = challengeHint && (!account || codeFields.length > 0 || emailText.test(heading)
        || /(?:enter|type|provide|sent|submit|输入|发送).{0,60}(?:\bcode\b|one.time password|验证码)/i.test(copy));
    const email = challenge && (emailText.test(title + ' ' + body)
        || /e-?mail|邮箱|邮件/i.test(body) || codeFields.some(el => /email/i.test(el.name)));
    const twoFactor = challenge && !email;
    const rejected = /incorrect|invalid|failed|not match|错误|不正确/i.test(alert);
    // Offer a native code field only for an unambiguous, same-origin POST.
    // Leave CAPTCHA, consent requests and unfamiliar forms to the provider.
    const codeInputs = codeFields.filter(el => el.form && !el.disabled && !el.readOnly);
    const formForCode = codeInputs[0]?.form;
    const splitCode = codeInputs.length > 1 && codeInputs.length <= 10 && codeInputs.every(el => el.maxLength === 1);
    const submitters = formForCode ? Array.from(formValue(formForCode, 'elements')).filter(el =>
        el.type === 'submit' && shown(el) && !el.disabled) : [];
    const confirmers = submitters.filter(el => {
        const label = (el.innerText || el.getAttribute('value') || '').trim();
        return /verify|confirm|continue|submit|authenticate|validate|log ?in|验证|确认|继续|提交/i.test(label)
            && !/resend|send (?:a )?(?:new|another)|重新发送/i.test(label);
    });
    const confirmation = confirmers.length === 1 ? confirmers[0] : submitters.length === 1
        && !/cancel|send|back|取消|发送|返回/i.test(submitters[0].innerText || submitters[0].getAttribute('value') || '')
        ? submitters[0] : null;
    function acceptsCode() {
        if (!challenge || login || captcha || !formForCode || (!splitCode && codeInputs.length !== 1)
            || codeInputs.some(el => el.form !== formForCode) || (submitters.length && !confirmation)) return false;
        if (Array.from(formValue(formForCode, 'elements')).some(el => shown(el) && !el.disabled
            && !codeInputs.includes(el) && !/^(hidden|button|submit|reset|fieldset)$/i.test(el.type || el.localName))) return false;
        const url = new URL(confirmation?.hasAttribute('formaction') ? confirmation.formAction : formValue(formForCode, 'action'));
        const method = confirmation?.hasAttribute('formmethod') ? confirmation.formMethod : formValue(formForCode, 'method');
        const target = confirmation?.formTarget || formValue(formForCode, 'target');
        return url.origin === location.origin && !url.username && !url.password && method.toLowerCase() === 'post'
            && (!target || target === '_self');
    }
    const accepts = acceptsCode();
    const invalidCode = challenge && (rejected || /invalid (?:verification )?code|incorrect (?:verification )?code|code (?:is )?(?:incorrect|invalid)|验证码.{0,5}(?:错误|无效)/i.test(body));
    const expiredCode = challenge && /code (?:has )?expired|expired (?:verification )?code|验证码.{0,5}过期/i.test(body);
    const flags = { email, twoFactor, captcha, login, rejected, account, clientHome, services, hasRows, accepts, invalidCode, expiredCode,
                    exportAvailable: !!exportControl };
    """#

    static let inspect = snapshot + "\nreturn flags;"

    /// Only populate the provider's actual same-origin password form, once per attempt.
    static let submitLogin = snapshot + "\n" + #"""
    if (location.origin !== expectedOrigin || !login || challenge) return 'changed';
    const form = pass.form;
    const submit = Array.from(form.querySelectorAll('button:not([type]), button[type="submit"], input[type="submit"]')).find(shown);
    const action = submit?.hasAttribute('formaction') ? submit.formAction : formValue(form, 'action');
    const method = submit?.hasAttribute('formmethod') ? submit.formMethod : formValue(form, 'method');
    const loginURL = new URL(action, document.baseURI);
    const target = formValue(form, 'target');
    if (loginURL.origin !== location.origin || loginURL.username || loginURL.password || method.toLowerCase() !== 'post'
        || (target && target !== '_self') || (submit?.formTarget && submit.formTarget !== '_self')) return 'manual';
    for (const [field, value] of [[user, loginEmail], [pass, loginPassword]]) {
        field.value = value;
        field.dispatchEvent(new Event('input', { bubbles: true }));
        field.dispatchEvent(new Event('change', { bubbles: true }));
    }
    if (captcha) return 'captcha';
    if (!form.checkValidity()) return 'manual';
    if (submit) form.requestSubmit(submit); else form.requestSubmit();
    return 'submitted';
    """#

    /// Invoked only by the user's Verify action. No field values are returned.
    static let submitCode = snapshot + "\n" + #"""
    if (!accepts || location.origin !== expectedOrigin || expectedEmail !== email) return 'webpage';
    if (splitCode && enteredCode.length !== codeInputs.length) return 'invalid';
    if (!splitCode && codeInputs[0].maxLength > 0 && enteredCode.length > codeInputs[0].maxLength) return 'invalid';
    for (const [index, field] of codeInputs.entries()) {
        field.value = splitCode ? enteredCode[index] : enteredCode;
        field.dispatchEvent(new Event('input', { bubbles: true }));
        field.dispatchEvent(new Event('change', { bubbles: true }));
    }
    if (!formForCode.checkValidity()) return 'invalid';
    if (confirmation) formForCode.requestSubmit(confirmation); else formForCode.requestSubmit();
    return 'submitted';
    """#

    /// Use the export advertised on the authenticated services page only.
    /// Never post interactive fields, follow cross-origin redirects or inspect an OTP value.
    static let readServices = snapshot + "\n" + #"""
    if (location.origin !== expectedOrigin || challenge || captcha || login || !services || !exportControl)
        return { changed: true };
    const form = exportControl.form;
    const target = exportControl.href || exportControl.dataset.href || exportControl.dataset.url
        || (exportControl.hasAttribute('formaction') ? exportControl.formAction : (form && formValue(form, 'action')));
    if (!target) return { unsupported: true };
    const url = new URL(target, document.baseURI);
    if (url.origin !== location.origin || url.username || url.password) return { unsupported: true };
    const options = { credentials: 'same-origin', mode: 'same-origin', cache: 'no-store' };
    if (form) {
        if (Array.from(formValue(form, 'elements')).some(el => !/^(hidden|submit|button)$/i.test(el.type))) return { unsupported: true };
        const data = new URLSearchParams(new FormData(form));
        if (exportControl.name) data.set(exportControl.name, exportControl.value);
        const method = exportControl.hasAttribute('formmethod') ? exportControl.formMethod : formValue(form, 'method');
        if (method.toLowerCase() === 'post') {
            options.method = 'POST';
            options.body = data;
        } else {
            for (const [k, v] of data) url.searchParams.set(k, v);
        }
    }
    const response = await fetch(url, options);
    const payload = await response.text();
    if (/<(?:form|input)\b/i.test(payload)) {
        return { review: response.url, status: response.status };
    }
    return { status: response.status, csv: response.ok ? payload : '' };
    """#
}
