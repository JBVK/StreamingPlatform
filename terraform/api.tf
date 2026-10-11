resource "aws_apigatewayv2_api" "playback" {
  name          = "${local.name_prefix}-playback"
  protocol_type = "HTTP"

  cors_configuration {
    allow_origins     = ["https://${aws_cloudfront_distribution.platform.domain_name}"]
    allow_methods     = ["POST"]
    allow_headers     = ["authorization", "content-type"]
    allow_credentials = true
  }
}

resource "aws_apigatewayv2_authorizer" "cognito" {
  api_id           = aws_apigatewayv2_api.playback.id
  name             = "cognito"
  authorizer_type  = "JWT"
  identity_sources = ["$request.header.Authorization"]

  jwt_configuration {
    audience = [aws_cognito_user_pool_client.spa.id]
    issuer   = "https://${aws_cognito_user_pool.users.endpoint}"
  }
}

resource "aws_apigatewayv2_integration" "playback" {
  api_id                 = aws_apigatewayv2_api.playback.id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_function.playback.invoke_arn
  integration_method     = "POST"
  payload_format_version = "2.0"
}

resource "aws_apigatewayv2_route" "playback" {
  api_id             = aws_apigatewayv2_api.playback.id
  route_key          = "POST /playback"
  target             = "integrations/${aws_apigatewayv2_integration.playback.id}"
  authorization_type = "JWT"
  authorizer_id      = aws_apigatewayv2_authorizer.cognito.id
}

resource "aws_apigatewayv2_stage" "default" {
  api_id      = aws_apigatewayv2_api.playback.id
  name        = "$default"
  auto_deploy = true
}

resource "aws_lambda_permission" "api_invoke_playback" {
  statement_id  = "AllowExecutionFromHttpApi"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.playback.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.playback.execution_arn}/*/*"
}
