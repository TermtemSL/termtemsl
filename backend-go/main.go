package main

import (
	"context"
	"log"
	"net"
	"net/http"
	"time"

	"github.com/gin-gonic/gin"
	swaggerFiles "github.com/swaggo/files"
	ginSwagger "github.com/swaggo/gin-swagger"

	"project-backend/auth"
	"project-backend/config"
	"project-backend/database"
	_ "project-backend/docs"
	"project-backend/middleware"
	"project-backend/routes"
	"project-backend/services"
)

// @title TermtemSL Backend API
// @version 1.0
// @description Backend API for TermtemSL Sign Language Application
// @host localhost:8080
// @BasePath /
// @securityDefinitions.apikey BearerAuth
// @in header
// @name Authorization
// @description Enter a Supabase access token as: Bearer <token>
func main() {
	cfg, err := config.Load()
	if err != nil {
		log.Fatal(err)
	}

	db, err := database.Open(cfg.DatabaseURL)
	if err != nil {
		log.Fatal("database initialization failed, check the private connection settings")
	}
	defer db.Close()

	log.Println("Database connection established")

	// The verifier downloads only Supabase's public signing keys. Go never
	// receives the private signing key, legacy JWT secret, or user passwords.
	verifierCtx, cancelVerifier := context.WithCancel(context.Background())
	defer cancelVerifier()

	authVerifier, err := auth.NewJWKSVerifier(
		verifierCtx,
		cfg.SupabaseJWTIssuer,
		cfg.SupabaseJWTAudience,
	)
	if err != nil {
		log.Fatal("authentication verifier initialization failed, check Supabase settings")
	}
	defer func() {
		shutdownCtx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		if err := authVerifier.Shutdown(shutdownCtx); err != nil {
			log.Printf("authentication verifier shutdown failed: %v", err)
		}
	}()

	// Avoid logging request URLs, headers and Supabase tokens.
	r := gin.New()
	r.Use(gin.CustomRecoveryWithWriter(nil, func(c *gin.Context, _ any) {
		c.AbortWithStatusJSON(500, gin.H{"error": "internal server error"})
	}))

	// Only the configured browser origins may read cross-origin responses.
	r.Use(middleware.BrowserCORS())

	// Public routes: health, the legacy upload endpoint, and Swagger remain
	// accessible without an access token during this milestone.
	routes.RegisterHealthRoutes(r, db)
	routes.RegisterVideoRoutes(r)
	r.GET("/swagger/*any", ginSwagger.WrapHandler(swaggerFiles.Handler))

	// Every route registered on this group receives a verified Supabase user
	// identity before its handler runs.
	protectedAPI := r.Group("/api")
	protectedAPI.Use(middleware.RequireAuth(authVerifier))
	// Both stores reuse the connection pool. Each query receives the signed-in UUID.
	history := database.History{DB: db}
	learning := database.Learning{DB: db}
	routes.RegisterAuthRoutes(protectedAPI, learning)
	routes.RegisterHistoryRoutes(protectedAPI, history)
	routes.RegisterLearningRoutes(protectedAPI, learning)
	// All three sources use the same authenticated route to Python.
	routes.RegisterProcessingRoutes(protectedAPI, services.NewAIClient(cfg.AIServiceURL), history)

	log.Printf("Server listening on %s", net.JoinHostPort(cfg.BindAddress, cfg.Port))
	log.Printf("Swagger UI: http://localhost:%s/swagger/index.html", cfg.Port)

	// Give uploads a finite read time and leave room for Python's 120s deadline.
	server := &http.Server{
		Addr:              net.JoinHostPort(cfg.BindAddress, cfg.Port),
		Handler:           r,
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       45 * time.Second,
		WriteTimeout:      175 * time.Second,
		IdleTimeout:       60 * time.Second,
		MaxHeaderBytes:    32 << 10,
	}
	if err := server.ListenAndServe(); err != nil {
		log.Fatal(err)
	}
}
