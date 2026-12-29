require "spec_helper"

TEXT_PARAMS_CSRF = "the-csrf-token"
TEXT_PARAMS_MARKER = "marker-4c1f"

# values which are not plain text for a JSON parser
TEXT_PARAMS_ODD_VALUES = {
  "an object" => %({"raw":"(select '#{TEXT_PARAMS_MARKER}')"}),
  "an object within an array" => %([{"raw":"(select '#{TEXT_PARAMS_MARKER}')"}]),
  "an array" => %(["a","b"]),
  "a number" => "1234",
  "a boolean" => "true",
  "null" => "null"
}

# The parameters of the sign-in, the language switch and the password reset
# are text: a login, an e-mail address, a locale, a token, a password. They
# are sent by anybody, signed in or not. Whatever is sent, it is handled as
# the text it is: a value that looks like JSON is not turned into something
# else, and a value that is not usable is answered like an unknown one.
feature "Text parameters of sign-in, language and password reset" do
  def client
    Faraday.new(url: http_base_url, headers: {
      accept: "text/html",
      cookie: "leihs-anti-csrf-token=#{TEXT_PARAMS_CSRF}",
      referer: "#{http_base_url}/"
    }) do |conn|
      conn.request :url_encoded
      conn.adapter Faraday.default_adapter
    end
  end

  def get(path, params)
    client.get(path, params)
  end

  def post(path, params)
    client.post(path, params.merge("csrf-token" => TEXT_PARAMS_CSRF))
  end

  def expect_handled_as_text(resp)
    expect(resp.status).to be < 500
    expect(resp.status).not_to be == 409
    expect(resp.body.to_s).not_to include "ERROR"
    expect(resp.body.to_s).not_to include "select '#{TEXT_PARAMS_MARKER}'"
    expect(resp.headers.to_h.to_s).not_to include TEXT_PARAMS_MARKER
  end

  def session_cookie?(resp)
    resp.headers["set-cookie"].to_s.include? "leihs-user-session"
  end

  before :each do
    database[:system_and_security_settings].update(external_base_url: http_base_url)
    database[:smtp_settings].update(enabled: true,
      default_from_address: "noreply@example.com")
    @admin = FactoryBot.create :admin
    @user = FactoryBot.create :user, is_admin: false, is_system_admin: false,
      email: "user@example.com", password: "the-password"
  end

  context "odd values" do
    TEXT_PARAMS_ODD_VALUES.each do |name, value|
      scenario "#{name} as user of the sign-in" do
        expect_handled_as_text get("/sign-in", {user: value})
        resp = post("/sign-in", {user: value, password: "x"})
        expect_handled_as_text resp
        expect(session_cookie?(resp)).to be false
      end

      scenario "#{name} as user of the password reset request" do
        expect_handled_as_text get("/forgot-password", {user: value})
        expect_handled_as_text post("/forgot-password", {user: value})
        expect(database[:user_password_resets].count).to be == 0
        expect(database[:emails].count).to be == 0
      end

      scenario "#{name} as token of the password reset" do
        expect_handled_as_text get("/reset-password", {token: value})
        resp = post("/reset-password", {token: value, newPassword: "new-password"})
        expect_handled_as_text resp
        expect(resp.status).to be >= 400
      end

      scenario "#{name} as locale of the language switch" do
        resp = post("/my/language", {locale: value})
        expect_handled_as_text resp
        expect(resp.status).to be == 422
        expect(resp.headers["set-cookie"].to_s).not_to include "leihs-user-locale"
      end
    end

    scenario "a parameter sent twice" do
      expect_handled_as_text client.get("/sign-in?user=a&user=b")
      expect_handled_as_text client.get("/forgot-password?user=a&user=b")
      expect_handled_as_text client.get("/reset-password?token=a&token=b")
    end
  end

  context "the language switch" do
    scenario "works for an active language" do
      locale = database[:languages].where(active: true, default: false).first[:locale]
      resp = post("/my/language", {locale: locale})
      expect(resp.status).to be == 302
      expect(resp.headers["set-cookie"]).to include "leihs-user-locale=#{locale}"
    end

    scenario "refuses a language which is not active and an unknown one" do
      inactive = database[:languages].where(default: false).first[:locale]
      database[:languages].where(locale: inactive).update(active: false)
      [inactive, "xx-XX"].each do |locale|
        resp = post("/my/language", {locale: locale})
        expect(resp.status).to be == 422
        expect(resp.headers["set-cookie"].to_s).not_to include "leihs-user-locale"
      end
    end
  end

  context "values which look like JSON but are text" do
    scenario "sign in with a login consisting of digits only, also with a leading zero" do
      %w[1234 0123].each do |login|
        user = FactoryBot.create :user, is_admin: false, is_system_admin: false,
          login: login, password: "the-password"
        expect(get("/sign-in", {user: login}).status).to be == 200
        resp = post("/sign-in", {user: login, password: "the-password"})
        expect(resp.status).to be == 302
        expect(session_cookie?(resp)).to be true
        expect(database[:user_sessions].where(user_id: user.id).count).to be == 1
      end
    end

    scenario "sign in with a password which reads as a number" do
      user = FactoryBot.create :user, is_admin: false, is_system_admin: false,
        password: "1e3"
      resp = post("/sign-in", {user: user.email, password: "1e3"})
      expect(resp.status).to be == 302
      expect(session_cookie?(resp)).to be true
      expect(session_cookie?(post("/sign-in", {user: user.email, password: "1000.0"}))).to be false
    end
  end

  context "the steps of the sign-in" do
    def page_props(resp)
      JSON.parse(CGI.unescape(
        Nokogiri::HTML(resp.body).at_css("body")["data-page-props"]
      ))
    end

    scenario "the first step with an empty password field asks for the password" do
      resp = post("/sign-in", {:user => @user.email, :password => "",
                               "return-to" => "/borrow/"})
      expect(resp.status).to be == 200
      expect(session_cookie?(resp)).to be false
      props = page_props(resp)
      expect(props["authFlow"]["returnTo"]).to be == "/borrow/"
      expect(props["flashMessages"].to_a).to be_empty
    end

    scenario "a wrong password keeps the page to return to" do
      resp = post("/sign-in", {:user => @user.email, :password => "wrong",
                               "return-to" => "/borrow/"})
      expect(resp.status).to be == 401
      expect(page_props(resp)["authFlow"]["returnTo"]).to be == "/borrow/"

      resp = post("/sign-in", {:user => @user.email, :password => "the-password",
                               "return-to" => "/borrow/"})
      expect(resp.status).to be == 302
      expect(resp.headers["location"]).to be == "/borrow/"
    end
  end

  context "the password reset" do
    scenario "works from the request to the sign-in, with a password which reads as a number" do
      expect(post("/forgot-password", {user: @user.email}).status).to be == 200

      resets = database[:user_password_resets].where(user_id: @user.id).all
      expect(resets.count).to be == 1
      token = resets.first[:token]
      expect(token).to match(/\A[0-9A-HJKMNP-TV-Z]{20}\z/)
      expect(database[:emails].where(user_id: @user.id).first[:body]).to include token

      expect(get("/reset-password", {token: token}).status).to be == 200
      expect(post("/reset-password", {token: token, newPassword: "1e3"}).status).to be == 200

      expect(session_cookie?(post("/sign-in", {user: @user.email, password: "the-password"}))).to be false
      expect(session_cookie?(post("/sign-in", {user: @user.email, password: "1000.0"}))).to be false
      expect(session_cookie?(post("/sign-in", {user: @user.email, password: "1e3"}))).to be true
    end

    scenario "tokens do not repeat" do
      tokens = 20.times.map do
        post("/forgot-password", {user: @user.email})
        database[:user_password_resets].where(user_id: @user.id).order(:created_at).last[:token]
      end
      expect(tokens.uniq.count).to be == 20
    end

    scenario "is refused without a new password" do
      post("/forgot-password", {user: @user.email})
      token = database[:user_password_resets].where(user_id: @user.id).first[:token]
      expect(post("/reset-password", {token: token}).status).to be == 422
      expect(session_cookie?(post("/sign-in", {user: @user.email, password: "the-password"}))).to be true
    end
  end
end
