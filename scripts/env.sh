# Point the AWS CLI at the local AWS Emulator. Must be *sourced*:  source scripts/env.sh
EMU_PORT="${EMU_PORT:-9297}"
EMU_DIR="$HOME/.aws/emulator/$EMU_PORT"
export AWS_ENDPOINT_URL="https://127.0.0.1:$EMU_PORT"
export AWS_SHARED_CREDENTIALS_FILE="$EMU_DIR/emulator_credentials"
export AWS_CONFIG_FILE="$EMU_DIR/config"
export AWS_CA_BUNDLE="$EMU_DIR/ca.pem"
export AWS_EC2_METADATA_DISABLED=true
export AWS_DISABLE_HOST_PREFIX_INJECTION=true
export AWS_REGION=us-east-1
export AWS_DEFAULT_REGION=us-east-1
unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN AWS_PROFILE
export NO_PROXY="127.0.0.1,localhost${NO_PROXY:+,$NO_PROXY}"
export no_proxy="$NO_PROXY"

# Health check of the emulator itself, not just of a leftover certificate file
if aws sts get-caller-identity >/dev/null 2>&1; then
  echo "OK: AWS calls go to $AWS_ENDPOINT_URL (emulator answering)"
else
  echo "WARNING: emulator not answering at $AWS_ENDPOINT_URL. Start it: aws-emulator"
fi
