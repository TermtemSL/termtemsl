package routes

import (
	"context"
	"net/http"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"project-backend/middleware"
	"project-backend/model"
)

type AdminAccess interface {
	IsAdmin(context.Context, uuid.UUID) (bool, error)
}

type authHandler struct{ access AdminAccess }

// RegisterAuthRoutes attaches endpoints that require a verified Supabase user.
// The caller must pass a RouterGroup configured with RequireAuth.
func RegisterAuthRoutes(protected *gin.RouterGroup, access AdminAccess) {
	protected.GET("/me", authHandler{access}.Me)
}

// Me godoc
// @Summary Return the authenticated user
// @Description Returns the UUID from the verified Supabase access token
// @Tags Authentication
// @Produce json
// @Security BearerAuth
// @Success 200 {object} model.MeResponse
// @Failure 401 {object} map[string]string "missing or invalid bearer token"
// @Router /api/me [get]
func (h authHandler) Me(c *gin.Context) {
	userID, ok := middleware.UserIDFromContext(c)
	if !ok {
		// This defensive check keeps the endpoint safe if it is accidentally
		// registered outside the protected route group in the future.
		c.JSON(http.StatusUnauthorized, gin.H{"error": "unauthorized"})
		return
	}

	// This flag only controls whether Flutter shows the admin link.
	// The server checks permission again whenever the user list is opened.
	result := model.MeResponse{ID: userID.String()}
	if h.access != nil {
		ctx, cancel := dbContext(c)
		defer cancel()
		allowed, err := h.access.IsAdmin(ctx, userID)
		result.IsAdmin = err == nil && allowed
	}
	c.JSON(http.StatusOK, result)
}
